package com.omnilink.parser

import com.omnilink.data.Node
import com.omnilink.data.NodeProtocol
import org.yaml.snakeyaml.LoaderOptions
import org.yaml.snakeyaml.Yaml
import org.yaml.snakeyaml.constructor.SafeConstructor

enum class SubscriptionFormat { CLASH_YAML, MIHOMO_YAML, SING_BOX_JSON, SIP008_JSON, V2RAY_BASE64, URI_LIST, UNKNOWN }

data class ImportIssue(
    val index: Int,
    val name: String?,
    val protocol: String?,
    val reason: String
)

data class SubscriptionImportResult(
    val format: SubscriptionFormat,
    val nodes: List<Node>,
    val skipped: List<ImportIssue>,
    val errors: List<ImportIssue>,
    val totalEntries: Int
) {
    val parsedCount: Int get() = nodes.size
    val skippedCount: Int get() = skipped.size
    val failedCount: Int get() = errors.size
}

/**
 * Offline subscription content parser. Network fetching is intentionally kept outside
 * this class so the parser can be deterministic and fully covered by unit tests.
 */
object SubscriptionParser {
    private val unsupported = setOf("ssr", "snell", "mieru", "sstp", "openvpn", "openconnect")
    private val nonProxyOutbounds = setOf("direct", "block", "dns", "dns-out", "selector", "urltest", "load-balance")

    fun parse(content: String): SubscriptionImportResult {
        val text = content.trim().removePrefix("\uFEFF")
        if (text.isBlank()) return result(SubscriptionFormat.UNKNOWN, emptyList(), emptyList(),
            listOf(issue(1, null, null, "订阅内容为空")), 0)

        if (looksLikeStructured(text)) return parseStructuredSafely(text)

        // Many subscription providers Base64-wrap the entire Clash/Mihomo YAML or
        // sing-box JSON document, not just a list of V2Ray URI lines.
        val decoded = NodeUriParser.decodeBase64(text)
        if (decoded != null && decoded != text && decoded.isNotBlank()) {
            val decodedText = decoded.trim().removePrefix("\uFEFF")
            if (looksLikeStructured(decodedText)) return parseStructuredSafely(decodedText)
            if (looksLikeUriPayload(decodedText)) {
                val parsed = parseUriLines(decodedText, SubscriptionFormat.V2RAY_BASE64)
                if (parsed.totalEntries > 0) return parsed
            }
        }
        return parseUriLines(text, SubscriptionFormat.URI_LIST)
    }

    private fun parseStructuredSafely(text: String): SubscriptionImportResult =
        runCatching { parseStructured(load(text)) }.getOrElse {
            result(SubscriptionFormat.UNKNOWN, emptyList(), emptyList(),
                listOf(issue(1, null, null, "配置格式无法解析：${it.message ?: "未知错误"}")), 0)
        }

    private fun looksLikeStructured(text: String): Boolean {
        if (text.startsWith("{") || text.startsWith("[")) return true
        return text.lineSequence().take(80).any { line ->
            val candidate = line.trimStart()
            candidate.startsWith("proxies:") || candidate.startsWith("outbounds:") ||
                candidate.startsWith("proxy-providers:") || candidate.startsWith("proxy-groups:")
        }
    }

    private fun looksLikeUriPayload(text: String): Boolean =
        text.lineSequence().any { line ->
            val value = line.trim()
            value.contains("://") && value.substringBefore("://").lowercase() in
                setOf("ss", "ssr", "vmess", "vless", "trojan", "hysteria", "hysteria2", "hy2", "tuic", "socks", "socks5", "http", "https", "snell", "mieru", "sstp", "anytls", "wireguard", "ssh", "shadowtls")
        }

    private fun parseUriLines(text: String, format: SubscriptionFormat): SubscriptionImportResult {
        val nodes = mutableListOf<Node>()
        val skipped = mutableListOf<ImportIssue>()
        val errors = mutableListOf<ImportIssue>()
        val lines = text.lineSequence().map(String::trim)
            .filter { it.isNotEmpty() && !it.startsWith("#") && !it.startsWith("//") }.toList()
        lines.forEachIndexed { index, line ->
            val scheme = line.substringBefore("://", "").lowercase().ifBlank { null }
            if (scheme != null && scheme in unsupported) {
                skipped += issue(index + 1, line.substringAfter('#', "").ifBlank { null }, scheme,
                    "协议 $scheme 当前没有可用内核适配器，已明确跳过")
            } else {
                val parsed = NodeUriParser.parse(line)
                parsed.onSuccess(nodes::add).onFailure {
                    errors += issue(index + 1, null, scheme, it.message ?: "URI 解析失败")
                }
            }
        }
        return result(format, nodes, skipped, errors, lines.size)
    }

    private fun parseStructured(root: Any?): SubscriptionImportResult {
        if (root is Map<*, *>) {
            val proxies = root["proxies"] as? List<*>
            if (proxies != null) {
                val isMihomo = proxies.filterIsInstance<Map<*, *>>().any { proxy ->
                    proxy.keys.any { it.toString() in setOf("dialer-proxy", "smux", "interface-name", "routing-mark", "ip-version") }
                } || root.containsKey("proxy-providers") || root.containsKey("listeners")
                return parseClash(proxies, if (isMihomo) SubscriptionFormat.MIHOMO_YAML else SubscriptionFormat.CLASH_YAML)
            }
            val outbounds = root["outbounds"] as? List<*>
            if (outbounds != null) return parseSingBox(outbounds)
            error("未找到 proxies 或 outbounds 节点列表")
        }
        if (root is List<*>) return parseSip008(root)
        error("不支持的配置根结构")
    }

    private fun parseClash(entries: List<*>, format: SubscriptionFormat): SubscriptionImportResult {
        val nodes = mutableListOf<Node>()
        val skipped = mutableListOf<ImportIssue>()
        val errors = mutableListOf<ImportIssue>()
        entries.forEachIndexed { index, item ->
            val map = item as? Map<*, *>
            if (map == null) {
                errors += issue(index + 1, null, null, "节点条目不是对象")
            } else {
                val type = map.text("type")?.lowercase()
                val name = map.text("name")
                if (type in unsupported) {
                    skipped += issue(index + 1, name, type, "协议 $type 当前没有可用内核适配器，已明确跳过")
                } else {
                    runCatching { clashNode(map) }
                        .onSuccess(nodes::add)
                        .onFailure { errors += issue(index + 1, name, type, it.message ?: "Clash 节点解析失败") }
                }
            }
        }
        return result(format, nodes, skipped, errors, entries.size)
    }

    private fun clashNode(map: Map<*, *>): Node {
        val type = map.text("type")?.lowercase() ?: error("缺少 type")
        val protocol = when (type) {
            "ss" -> NodeProtocol.SHADOWSOCKS
            "vmess" -> NodeProtocol.VMESS
            "vless" -> NodeProtocol.VLESS
            "trojan" -> NodeProtocol.TROJAN
            "hysteria" -> NodeProtocol.HYSTERIA
            "hysteria2", "hy2" -> NodeProtocol.HYSTERIA2
            "tuic" -> NodeProtocol.TUIC
            "socks5", "socks" -> NodeProtocol.SOCKS5
            "http" -> NodeProtocol.HTTP
            "wireguard" -> NodeProtocol.WIREGUARD
            "ssh" -> NodeProtocol.SSH
            "anytls" -> NodeProtocol.ANYTLS
            "shadowtls" -> NodeProtocol.SHADOWTLS
            else -> error("未知或暂不支持的 Clash 协议类型：$type")
        }
        val server = map.text("server") ?: error("缺少 server")
        val port = map.number("port") ?: error("缺少有效 port")
        require(port in 1..65535) { "port 超出范围" }
        return Node(
            id = "${protocol.name.lowercase()}-${server.lowercase()}-$port-${(map.text("uuid") ?: map.text("password") ?: "").hashCode()}",
            name = map.text("name") ?: server,
            protocol = protocol,
            server = server,
            port = port,
            username = map.text("username"),
            password = map.text("password"),
            cipher = map.text("cipher"),
            uuid = map.text("uuid"),
            alterId = when {
                map.containsKey("alterId") -> map.number("alterId") ?: error("alterId 必须是有效整数")
                map.containsKey("alter-id") -> map.number("alter-id") ?: error("alter-id 必须是有效整数")
                else -> null
            },
            // Clash "type" is the proxy protocol (ss/vmess/vless...), not its transport.
            network = map.text("network") ?: when {
                map["ws-opts"] is Map<*, *> -> "ws"
                map["grpc-opts"] is Map<*, *> -> "grpc"
                map["http-upgrade-opts"] is Map<*, *> -> "httpupgrade"
                else -> null
            },
            tls = map.bool("tls") ?: (protocol == NodeProtocol.TROJAN || protocol == NodeProtocol.HYSTERIA2),
            sni = map.text("servername") ?: map.text("sni"),
            fingerprint = map.text("client-fingerprint"),
            flow = map.text("flow"),
            udp = map.bool("udp"),
            rawConfig = clashRawConfig(map)
        )
    }

    /** Flatten the nested transport/TLS fields commonly used by Clash and Mihomo. */
    private fun clashRawConfig(map: Map<*, *>): Map<String, String> {
        val raw = linkedMapOf<String, String>()
        map.forEach { (key, value) ->
            if (key != null && value != null && value !is Map<*, *> && value !is List<*>) {
                raw[key.toString()] = value.toString()
            }
        }
        val ws = map["ws-opts"] as? Map<*, *>
        ws?.text("path")?.let { raw["path"] = it }
        val wsHeaders = ws?.get("headers") as? Map<*, *>
        wsHeaders?.let { headers ->
            (headers.text("Host") ?: headers.text("host"))?.let { raw["host"] = it }
        }
        val grpc = map["grpc-opts"] as? Map<*, *>
        (grpc?.text("grpc-service-name") ?: grpc?.text("serviceName"))?.let { raw["serviceName"] = it }
        val httpUpgrade = map["http-upgrade-opts"] as? Map<*, *>
        httpUpgrade?.text("path")?.let { raw["path"] = it }
        httpUpgrade?.text("host")?.let { raw["host"] = it }
        (map["alpn"] as? List<*>)?.mapNotNull { it?.toString() }
            ?.takeIf { it.isNotEmpty() }?.let { raw["alpn"] = it.joinToString(",") }
        val reality = map["reality-opts"] as? Map<*, *>
        reality?.text("public-key")?.let {
            raw["pbk"] = it
            raw["security"] = "reality"
        }
        reality?.text("short-id")?.let { raw["sid"] = it }
        val obfs = map["obfs"] as? Map<*, *>
        obfs?.text("type")?.let { raw["obfs"] = it }
        obfs?.text("password")?.let { raw["obfs-password"] = it }
        if (map["smux"] is Map<*, *>) raw["smux"] = "true"
        return raw
    }

    private fun parseSingBox(entries: List<*>): SubscriptionImportResult {
        val nodes = mutableListOf<Node>()
        val skipped = mutableListOf<ImportIssue>()
        val errors = mutableListOf<ImportIssue>()
        entries.forEachIndexed { index, item ->
            val map = item as? Map<*, *>
            if (map == null) {
                errors += issue(index + 1, null, null, "outbound 条目不是对象")
            } else {
                val type = map.text("type")?.lowercase()
                val tag = map.text("tag")
                if (type in nonProxyOutbounds) {
                    skipped += issue(index + 1, tag, type, "这是策略/控制出站，不是独立节点，已保留在导入报告中")
                } else if (type in unsupported) {
                    skipped += issue(index + 1, tag, type, "协议 $type 当前没有可用内核适配器，已明确跳过")
                } else {
                    runCatching { singBoxNode(map) }
                        .onSuccess(nodes::add)
                        .onFailure { errors += issue(index + 1, tag, type, it.message ?: "sing-box outbound 解析失败") }
                }
            }
        }
        return result(SubscriptionFormat.SING_BOX_JSON, nodes, skipped, errors, entries.size)
    }

    private fun singBoxNode(map: Map<*, *>): Node {
        val type = map.text("type")?.lowercase() ?: error("缺少 outbound type")
        val protocol = when (type) {
            "shadowsocks" -> NodeProtocol.SHADOWSOCKS
            "vmess" -> NodeProtocol.VMESS
            "vless" -> NodeProtocol.VLESS
            "trojan" -> NodeProtocol.TROJAN
            "hysteria" -> NodeProtocol.HYSTERIA
            "hysteria2" -> NodeProtocol.HYSTERIA2
            "tuic" -> NodeProtocol.TUIC
            "socks" -> NodeProtocol.SOCKS5
            "http" -> NodeProtocol.HTTP
            "wireguard" -> NodeProtocol.WIREGUARD
            "ssh" -> NodeProtocol.SSH
            "shadowtls" -> NodeProtocol.SHADOWTLS
            "anytls" -> NodeProtocol.ANYTLS
            else -> error("未知或当前不支持的 sing-box outbound：$type")
        }
        val server = map.text("server") ?: error("缺少 server")
        val port = map.number("server_port") ?: error("缺少 server_port")
        require(port in 1..65535) { "server_port 超出范围" }
        val tls = map["tls"] as? Map<*, *>
        val transport = map["transport"] as? Map<*, *>
        val utls = tls?.get("utls") as? Map<*, *>
        return Node(
            id = "${protocol.name.lowercase()}-${server.lowercase()}-$port-${(map.text("uuid") ?: map.text("password") ?: "").hashCode()}",
            name = map.text("tag") ?: server,
            protocol = protocol,
            server = server,
            port = port,
            username = map.text("username"),
            password = map.text("password"),
            cipher = map.text("method"),
            uuid = map.text("uuid"),
            alterId = map.number("alter_id"),
            network = transport?.text("type") ?: map.text("network"),
            tls = tls != null && tls["enabled"] != false,
            sni = tls?.text("server_name"),
            fingerprint = utls?.text("fingerprint") ?: tls?.text("client_fingerprint"),
            flow = map.text("flow"),
            udp = map.bool("udp_over_tcp"),
            rawConfig = singBoxRawConfig(map, tls, transport)
        )
    }

    /** Flattens sing-box nested TLS and transport options into the shared node model. */
    private fun singBoxRawConfig(
        map: Map<*, *>,
        tls: Map<*, *>?,
        transport: Map<*, *>?
    ): Map<String, String> {
        val raw = linkedMapOf<String, String>()
        map.forEach { (key, value) ->
            if (key != null && value != null && value !is Map<*, *> && value !is List<*>) {
                raw[key.toString()] = value.toString()
            }
        }
        val headers = transport?.get("headers") as? Map<*, *>
        (headers?.text("Host") ?: headers?.text("host"))?.let { raw["host"] = it }
        transport?.text("path")?.let { raw["path"] = it }
        (transport?.text("service_name") ?: transport?.text("serviceName"))?.let {
            raw["serviceName"] = it
        }
        transport?.text("host")?.let { raw["host"] = it }
        tls?.get("insecure")?.let { raw["insecure"] = it.toString() }
        (tls?.get("alpn") as? List<*>)?.mapNotNull { it?.toString() }
            ?.takeIf { it.isNotEmpty() }?.let { raw["alpn"] = it.joinToString(",") }
        val reality = tls?.get("reality") as? Map<*, *>
        if (reality?.get("enabled") != false && reality != null) {
            reality.text("public_key")?.let {
                raw["pbk"] = it
                raw["security"] = "reality"
            }
            reality.text("short_id")?.let { raw["sid"] = it }
        }
        tls?.get("insecure")?.let { raw["insecure"] = it.toString() }
        val obfs = map["obfs"] as? Map<*, *>
        obfs?.text("type")?.let { raw["obfs"] = it }
        obfs?.text("password")?.let { raw["obfs-password"] = it }
        if (map["multiplex"] is Map<*, *>) raw["multiplex"] = "true"
        return raw
    }

    private fun parseSip008(entries: List<*>): SubscriptionImportResult {
        val nodes = mutableListOf<Node>()
        val errors = mutableListOf<ImportIssue>()
        entries.forEachIndexed { index, item ->
            val map = item as? Map<*, *>
            if (map == null) errors += issue(index + 1, null, null, "SIP008 条目不是对象")
            else runCatching {
                val server = map.text("server") ?: error("缺少 server")
                val port = map.number("server_port") ?: error("缺少 server_port")
                require(port in 1..65535) { "server_port 超出范围" }
                val method = map.text("method") ?: error("缺少 method")
                val password = map.text("password") ?: error("缺少 password")
                Node("ss-${server.lowercase()}-$port-${method.hashCode()}",
                    map.text("remarks") ?: map.text("name") ?: server,
                    NodeProtocol.SHADOWSOCKS, server, port, password = password, cipher = method,
                    rawConfig = map.toStringMap())
            }.onSuccess(nodes::add).onFailure {
                errors += issue(index + 1, map.text("remarks"), "ss", it.message ?: "SIP008 解析失败")
            }
        }
        return result(SubscriptionFormat.SIP008_JSON, nodes, emptyList(), errors, entries.size)
    }

    private fun load(text: String): Any? {
        val options = LoaderOptions().apply {
            isAllowDuplicateKeys = false
            codePointLimit = 2_000_000
            maxAliasesForCollections = 50
        }
        return Yaml(SafeConstructor(options)).load<Any?>(text)
    }

    private fun Map<*, *>.text(key: String): String? = this[key]?.toString()?.takeIf(String::isNotBlank)
    private fun Map<*, *>.number(key: String): Int? {
        val raw = this[key] ?: return null
        val text = raw.toString().trim()
        require(Regex("^-?\\d+$").matches(text)) { "$key 必须是有效整数，实际值：$text" }
        return text.toIntOrNull() ?: error("$key 超出整数范围：$text")
    }
    private fun Map<*, *>.bool(key: String): Boolean? = when (val value = this[key]) {
        is Boolean -> value
        null -> null
        else -> value.toString().toBooleanStrictOrNull()
    }
    private fun Map<*, *>.toStringMap(): Map<String, String> =
        entries.associate { it.key.toString() to (it.value?.toString() ?: "") }

    private fun issue(index: Int, name: String?, protocol: String?, reason: String) =
        ImportIssue(index, name, protocol, reason)

    private fun result(format: SubscriptionFormat, nodes: List<Node>, skipped: List<ImportIssue>,
                       errors: List<ImportIssue>, total: Int) =
        SubscriptionImportResult(format, nodes, skipped, errors, total)
}
