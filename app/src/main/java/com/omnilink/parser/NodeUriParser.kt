package com.omnilink.parser

import com.omnilink.data.Node
import com.omnilink.data.NodeProtocol
import org.yaml.snakeyaml.LoaderOptions
import org.yaml.snakeyaml.Yaml
import org.yaml.snakeyaml.constructor.SafeConstructor
import java.net.URI
import java.net.URLDecoder
import java.nio.charset.StandardCharsets
import java.util.Base64

/** URI-level parser. It deliberately rejects incomplete endpoints instead of inventing defaults. */
object NodeUriParser {
    private val unsupported = setOf("ssr", "snell", "mieru", "sstp", "openvpn")

    fun parse(input: String): Result<Node> = runCatching { parseOrThrow(input.trim()) }

    internal fun parseOrThrow(raw: String): Node {
        require(raw.isNotBlank()) { "URI 不能为空" }
        val scheme = raw.substringBefore("://", "").lowercase()
        require(scheme.isNotBlank()) { "缺少协议 scheme" }
        require(scheme !in unsupported) { "内核/适配器暂不支持协议：$scheme" }
        if (scheme == "vmess") return parseVmess(raw)
        if (scheme == "ss") return parseShadowsocks(raw)

        val uri = URI(raw)
        val protocol = when (scheme) {
            "socks", "socks5" -> NodeProtocol.SOCKS5
            "socks4" -> NodeProtocol.SOCKS4
            "http" -> NodeProtocol.HTTP
            "https" -> NodeProtocol.HTTPS
            "trojan" -> NodeProtocol.TROJAN
            "vless" -> NodeProtocol.VLESS
            "hysteria" -> NodeProtocol.HYSTERIA
            "hysteria2", "hy2" -> NodeProtocol.HYSTERIA2
            "tuic" -> NodeProtocol.TUIC
            "anytls" -> NodeProtocol.ANYTLS
            "wireguard" -> NodeProtocol.WIREGUARD
            "ssh" -> NodeProtocol.SSH
            "shadowtls" -> NodeProtocol.SHADOWTLS
            else -> error("无法识别的 URI 协议：$scheme")
        }
        val host = uri.host ?: error("无法解析服务器地址")
        val port = uri.port
        require(port in 1..65535) { "端口缺失或超出范围" }
        val query = queryMap(uri.rawQuery)
        val userInfo = uri.rawUserInfo?.let(::decode)
        val fragment = uri.rawFragment?.let(::decode)?.takeIf(String::isNotBlank)
        val credentialProtocols = setOf(NodeProtocol.SOCKS4, NodeProtocol.SOCKS5, NodeProtocol.HTTP, NodeProtocol.HTTPS)
        val tls = query["security"].equals("tls", true) ||
            query["security"].equals("reality", true) ||
            query["tls"].equals("true", true) ||
            protocol in setOf(NodeProtocol.TROJAN, NodeProtocol.HYSTERIA2, NodeProtocol.ANYTLS)
        return Node(
            id = stableId(protocol, host, port, userInfo),
            name = fragment ?: host,
            protocol = protocol,
            server = host,
            port = port,
            username = if (protocol in credentialProtocols) userInfo?.substringBefore(':') else null,
            password = when {
                protocol in credentialProtocols -> userInfo?.substringAfter(':', "")?.takeIf(String::isNotEmpty)
                protocol == NodeProtocol.VLESS || protocol == NodeProtocol.TUIC -> null
                else -> userInfo
            },
            uuid = if (protocol == NodeProtocol.VLESS || protocol == NodeProtocol.TUIC) userInfo else null,
            network = query["type"] ?: query["network"],
            tls = tls,
            sni = query["sni"] ?: query["peer"],
            fingerprint = query["fp"],
            flow = query["flow"],
            udp = query["udp"]?.toBooleanStrictOrNull(),
            rawUri = raw,
            rawConfig = query
        )
    }

    private fun parseShadowsocks(raw: String): Node {
        val body = raw.removePrefix("ss://")
        val name = body.substringAfter('#', "").takeIf(String::isNotBlank)?.let(::decode)
        val noFragment = body.substringBefore('#')
        val authority = noFragment.substringBefore('?')
        val decodedAuthority = if ('@' !in authority) decodeBase64(authority) ?: authority else authority
        val normalized = if (decodedAuthority.startsWith("ss://")) decodedAuthority.removePrefix("ss://") else decodedAuthority
        val userPart = normalized.substringBefore('@', "")
        val hostPart = normalized.substringAfter('@', "")
        require(userPart.isNotBlank() && hostPart.isNotBlank()) { "Shadowsocks URI 缺少 method/password 或服务器地址" }
        val credentials = if (':' in userPart) userPart else decodeBase64(userPart) ?: error("无法解码 Shadowsocks 凭据")
        val method = credentials.substringBefore(':')
        val secret = credentials.substringAfter(':', "")
        require(method.isNotBlank() && secret.isNotBlank()) { "Shadowsocks method/password 不完整" }
        val endpoint = URI("//$hostPart")
        val host = endpoint.host ?: error("无法解析 Shadowsocks 服务器")
        val port = endpoint.port
        require(port in 1..65535) { "Shadowsocks 端口缺失或无效" }
        val query = if ('?' in noFragment) queryMap(noFragment.substringAfter('?')) else emptyMap()
        return Node(stableId(NodeProtocol.SHADOWSOCKS, host, port, method), name ?: host,
            NodeProtocol.SHADOWSOCKS, host, port, password = secret, cipher = method,
            rawUri = raw, rawConfig = query)
    }

    private fun parseVmess(raw: String): Node {
        val encoded = raw.removePrefix("vmess://").substringBefore('#')
        val decoded = decodeBase64(encoded) ?: error("VMess 配置不是有效 Base64")
        val map = parseObject(decoded)
        val host = map.string("add") ?: error("VMess 缺少服务器 add")
        val port = map.int("port") ?: error("VMess 缺少端口 port")
        require(port in 1..65535) { "VMess 端口无效" }
        val uuid = map.string("id") ?: error("VMess 缺少 UUID")
        val tls = map.string("tls").equals("tls", true)
        return Node(stableId(NodeProtocol.VMESS, host, port, uuid),
            map.string("ps") ?: host, NodeProtocol.VMESS, host, port,
            uuid = uuid, alterId = map.int("aid"), network = map.string("net"),
            tls = tls, sni = map.string("sni") ?: map.string("host"),
            fingerprint = map.string("fp"), rawUri = raw, rawConfig = map.toStringMap())
    }

    private fun stableId(protocol: NodeProtocol, host: String, port: Int, identity: String?) =
        "${protocol.name.lowercase()}-${host.lowercase()}-$port-${(identity ?: "").hashCode()}"

    private fun queryMap(raw: String?): Map<String, String> = raw?.split('&')
        ?.filter(String::isNotBlank)?.associate {
            decode(it.substringBefore('=')) to decode(it.substringAfter('=', ""))
        } ?: emptyMap()

    private fun decode(value: String): String = runCatching {
        URLDecoder.decode(value.replace("+", "%2B"), StandardCharsets.UTF_8.name())
    }.getOrDefault(value)

    internal fun decodeBase64(value: String): String? {
        val clean = value.trim().replace('-', '+').replace('_', '/').replace(Regex("\\s"), "")
        val padded = clean + "=".repeat((4 - clean.length % 4) % 4)
        return runCatching { String(Base64.getDecoder().decode(padded), StandardCharsets.UTF_8) }
            .recoverCatching { String(Base64.getUrlDecoder().decode(padded), StandardCharsets.UTF_8) }
            .getOrNull()
    }

    internal fun parseObject(text: String): Map<*, *> {
        val options = LoaderOptions().apply {
            isAllowDuplicateKeys = false
            codePointLimit = 2_000_000
            maxAliasesForCollections = 50
        }
        val loaded = Yaml(SafeConstructor(options)).load<Any?>(text)
        return loaded as? Map<*, *> ?: error("配置内容不是对象")
    }

    internal fun Map<*, *>.string(key: String): String? = this[key]?.toString()?.takeIf(String::isNotBlank)
    internal fun Map<*, *>.int(key: String): Int? {
        val raw = this[key] ?: return null
        val text = raw.toString().trim()
        require(Regex("^-?\\d+$").matches(text)) { "$key 必须是整数，实际值：$text" }
        return text.toIntOrNull() ?: error("$key 超出整数范围：$text")
    }
    internal fun Map<*, *>.toStringMap(): Map<String, String> = entries.associate { it.key.toString() to (it.value?.toString() ?: "") }
}
