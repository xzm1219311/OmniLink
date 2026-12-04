package com.omnilink.core.singbox

import com.omnilink.data.Node
import com.omnilink.data.NodeProtocol

sealed interface SingBoxBuildResult {
    data class Success(val json: String) : SingBoxBuildResult
    data class Unsupported(val reason: String) : SingBoxBuildResult
}

/**
 * Converts the normalized single-node model into a conservative sing-box profile.
 * Complex formats that require missing credentials or multi-outbound relationships
 * are rejected rather than emitted as a config that looks valid but cannot connect.
 */
object SingBoxConfigBuilder {
    fun build(node: Node, routingPolicy: RoutingPolicy = RoutingPolicy()): SingBoxBuildResult {
        val outbound = when (val result = buildOutbound(node)) {
            is OutboundResult.Ready -> result.value
            is OutboundResult.Unsupported -> return SingBoxBuildResult.Unsupported(result.reason)
        }
        val root = linkedMapOf<String, Any?>(
            "log" to mapOf("level" to "info"),
            "inbounds" to listOf(
                mapOf(
                    "type" to "tun",
                    "tag" to "tun-in",
                    "interface_name" to "omnilink-tun",
                    "address" to listOf("172.19.0.1/30", "fdfe:dcba:9876::1/126"),
                    "mtu" to 9000,
                    "auto_route" to true,
                    "strict_route" to true,
                    "stack" to "mixed"
                )
            ),
            "outbounds" to listOf(outbound, mapOf("type" to "direct", "tag" to "direct")),
            "dns" to SingBoxDnsBuilder.build(
                "proxy",
                useProxyForDefault = routingPolicy.mode != RoutingMode.GLOBAL_DIRECT,
                directChinaDomains = routingPolicy.mode == RoutingMode.RULE && routingPolicy.chinaDirect
            ),
            "route" to SingBoxRoutingBuilder.build(routingPolicy)
        )
        return SingBoxBuildResult.Success(Json.encode(root))
    }

    internal sealed interface OutboundResult {
        data class Ready(val value: Map<String, Any?>) : OutboundResult
        data class Unsupported(val reason: String) : OutboundResult
    }

    internal fun buildOutbound(node: Node, tag: String = "proxy"): OutboundResult {
        val common = linkedMapOf<String, Any?>(
            "tag" to tag,
            "server" to node.server,
            "server_port" to node.port
        )
        if (node.server.isBlank() || node.port !in 1..65535) {
            return OutboundResult.Unsupported("服务器地址或端口无效")
        }
        unsupportedTransportReason(node)?.let { return OutboundResult.Unsupported(it) }
        if (node.rawConfig["security"]?.equals("reality", true) == true &&
            node.rawConfig["pbk"].isNullOrBlank() && node.rawConfig["public_key"].isNullOrBlank()) {
            return OutboundResult.Unsupported("Reality 缺少公钥 pbk")
        }
        when (node.protocol) {
            NodeProtocol.SHADOWSOCKS -> {
                if (!node.rawConfig["plugin"].isNullOrBlank()) {
                    return OutboundResult.Unsupported("当前 sing-box 适配器尚未支持 Shadowsocks 插件，已阻止静默丢弃插件参数")
                }
                common["type"] = "shadowsocks"
                common["method"] = node.cipher ?: return missing("Shadowsocks 加密方式")
                common["password"] = node.password ?: return missing("Shadowsocks 密码")
            }
            NodeProtocol.VMESS -> {
                common["type"] = "vmess"
                common["uuid"] = node.uuid ?: return missing("VMess UUID")
                common["security"] = node.cipher ?: node.rawConfig["scy"] ?: "auto"
                common["alter_id"] = node.alterId ?: 0
                transport(node)?.let { common["transport"] = it }
                tls(node)?.let { common["tls"] = it }
            }
            NodeProtocol.VLESS -> {
                common["type"] = "vless"
                common["uuid"] = node.uuid ?: return missing("VLESS UUID")
                node.flow?.takeIf(String::isNotBlank)?.let { common["flow"] = it }
                transport(node)?.let { common["transport"] = it }
                tls(node)?.let { common["tls"] = it }
            }
            NodeProtocol.TROJAN -> {
                common["type"] = "trojan"
                common["password"] = node.password ?: return missing("Trojan 密码")
                transport(node)?.let { common["transport"] = it }
                common["tls"] = tls(node, force = true)
            }
            NodeProtocol.HYSTERIA -> {
                common["type"] = "hysteria"
                val authString = node.password
                    ?: node.rawConfig["auth-str"]
                    ?: node.rawConfig["auth_str"]
                if (!authString.isNullOrBlank()) {
                    common["auth_str"] = authString
                } else {
                    val encodedAuth = node.rawConfig["auth"]
                        ?: return missing("Hysteria 认证信息")
                    common["auth"] = encodedAuth
                }
                common["up_mbps"] = bandwidthMbps(node, "up")
                    ?: return missing("Hysteria 上传带宽 up_mbps/up")
                common["down_mbps"] = bandwidthMbps(node, "down")
                    ?: return missing("Hysteria 下载带宽 down_mbps/down")
                node.rawConfig["obfs"]?.takeIf(String::isNotBlank)?.let { common["obfs"] = it }
                common["tls"] = tls(node, force = true)
            }
            NodeProtocol.HYSTERIA2 -> {
                common["type"] = "hysteria2"
                common["password"] = node.password ?: return missing("Hysteria2 密码")
                val obfsType = node.rawConfig["obfs"]?.takeIf(String::isNotBlank)
                if (obfsType != null) {
                    if (obfsType !in setOf("salamander", "gecko")) {
                        return OutboundResult.Unsupported("暂不支持 Hysteria2 混淆类型：$obfsType")
                    }
                    val obfsPassword = node.rawConfig["obfs-password"]
                        ?: node.rawConfig["obfs_password"]
                        ?: return missing("Hysteria2 混淆密码")
                    common["obfs"] = mapOf("type" to obfsType, "password" to obfsPassword)
                }
                common["tls"] = tls(node, force = true)
            }
            NodeProtocol.TUIC -> {
                common["type"] = "tuic"
                common["uuid"] = node.uuid ?: return missing("TUIC UUID")
                common["password"] = node.password ?: return missing("TUIC 密码")
                common["congestion_control"] = node.rawConfig["congestion_control"] ?: "bbr"
                common["tls"] = tls(node, force = true)
            }
            NodeProtocol.SOCKS4, NodeProtocol.SOCKS5 -> {
                common["type"] = "socks"
                common["version"] = if (node.protocol == NodeProtocol.SOCKS4) "4" else "5"
                node.username?.let { common["username"] = it }
                node.password?.let { common["password"] = it }
            }
            NodeProtocol.HTTP, NodeProtocol.HTTPS -> {
                common["type"] = "http"
                node.username?.let { common["username"] = it }
                node.password?.let { common["password"] = it }
                if (node.protocol == NodeProtocol.HTTPS || node.tls) common["tls"] = tls(node, force = true)
            }
            NodeProtocol.SSH -> {
                common["type"] = "ssh"
                common["user"] = node.username ?: return missing("SSH 用户名")
                node.password?.let { common["password"] = it }
            }
            NodeProtocol.ANYTLS -> {
                common["type"] = "anytls"
                common["password"] = node.password ?: return missing("AnyTLS 密码")
                common["tls"] = tls(node, force = true)
            }
            NodeProtocol.SHADOWTLS ->
                return OutboundResult.Unsupported("ShadowTLS 需要内层 detour 节点，当前单节点模型无法安全生成")
            NodeProtocol.WIREGUARD ->
                return OutboundResult.Unsupported("WireGuard 需要私钥、Peer 公钥和 AllowedIPs，当前节点模型字段不足")
            NodeProtocol.SHADOWSOCKS_R, NodeProtocol.MIERU, NodeProtocol.OPENVPN,
            NodeProtocol.OPENCONNECT, NodeProtocol.SNELL, NodeProtocol.UNKNOWN ->
                return OutboundResult.Unsupported("${node.protocol} 暂无经过验证的 sing-box 配置转换")
        }
        return OutboundResult.Ready(common)
    }

    /** Converts Hysteria bandwidth declarations to sing-box Mbps. */
    private fun bandwidthMbps(node: Node, direction: String): Double? {
        val raw = (node.rawConfig["${direction}_mbps"] ?: node.rawConfig[direction])
            ?.trim()?.takeIf(String::isNotEmpty) ?: return null
        val numeric = raw.toDoubleOrNull()
        if (numeric != null) return numeric.takeIf { it > 0.0 && it <= 1_000_000.0 }
        val match = Regex("""^(\d+(?:\.\d+)?)\s*([KMGT]?)([bB])ps$""")
            .matchEntire(raw) ?: return null
        val amount = match.groupValues[1].toDoubleOrNull() ?: return null
        val prefix = match.groupValues[2]
        val bytes = match.groupValues[3] == "B"
        val factor = when (prefix) {
            "" -> 1.0
            "K" -> 1_000.0
            "M" -> 1_000_000.0
            "G" -> 1_000_000_000.0
            "T" -> 1_000_000_000_000.0
            else -> return null
        }
        val mbps = amount * factor * (if (bytes) 8.0 else 1.0) / 1_000_000.0
        return mbps.takeIf { it > 0.0 && it <= 1_000_000.0 }
    }

    private fun missing(field: String) =
        OutboundResult.Unsupported("缺少必要字段：$field")

    private fun tls(node: Node, force: Boolean = false): Map<String, Any?>? {
        val security = node.rawConfig["security"]?.lowercase()
        val reality = security == "reality"
        if (!node.tls && !force && !reality) return null
        val result = linkedMapOf<String, Any?>(
            "enabled" to true,
            "server_name" to (node.sni ?: node.server)
        )
        node.fingerprint?.takeIf(String::isNotBlank)?.let {
            result["utls"] = mapOf("enabled" to true, "fingerprint" to it)
        }
        val skipCertificateVerification =
            node.rawConfig["skip-cert-verify"].equals("true", ignoreCase = true) ||
                node.rawConfig["insecure"].equals("true", ignoreCase = true) ||
                node.rawConfig["allowInsecure"].equals("1", ignoreCase = true) ||
                node.rawConfig["allowInsecure"].equals("true", ignoreCase = true)
        if (skipCertificateVerification) result["insecure"] = true
        (node.rawConfig["skip-cert-verify"] ?: node.rawConfig["skip_cert_verify"] ?: node.rawConfig["insecure"])
            ?.toBooleanStrictOrNull()?.let { result["insecure"] = it }
        node.rawConfig["alpn"]?.split(',')?.map(String::trim)?.filter(String::isNotBlank)
            ?.takeIf { it.isNotEmpty() }?.let { result["alpn"] = it }
        if (reality) {
            val publicKey = node.rawConfig["pbk"] ?: node.rawConfig["public_key"]
            if (publicKey.isNullOrBlank()) return null
            result["reality"] = mapOf(
                "enabled" to true,
                "public_key" to publicKey,
                "short_id" to (node.rawConfig["sid"] ?: node.rawConfig["short_id"] ?: "")
            )
        }
        return result
    }

    private fun unsupportedTransportReason(node: Node): String? {
        if (!node.rawConfig["dialer-proxy"].isNullOrBlank()) {
            return "节点依赖 Clash dialer-proxy，当前尚未转换该上游关系"
        }
        if (!node.rawConfig["smux"].isNullOrBlank() || !node.rawConfig["multiplex"].isNullOrBlank()) {
            return "节点包含尚未适配的多路复用参数，已阻止静默丢弃"
        }
        val network = (node.network ?: node.rawConfig["network"])?.lowercase() ?: return null
        return if (network in setOf("tcp", "raw", "none", "ws", "websocket", "grpc", "httpupgrade")) null
        else "暂不支持 sing-box 传输类型：$network"
    }

    private fun transport(node: Node): Map<String, Any?>? {
        val network = (node.network ?: node.rawConfig["network"])?.lowercase() ?: return null
        return when (network) {
            "ws", "websocket" -> {
                val headers = linkedMapOf<String, String>()
                node.rawConfig["host"]?.takeIf(String::isNotBlank)?.let { headers["Host"] = it }
                linkedMapOf<String, Any?>(
                    "type" to "ws",
                    "path" to (node.rawConfig["path"] ?: "/"),
                    "headers" to headers
                )
            }
            "grpc" -> mapOf(
                "type" to "grpc",
                "service_name" to (node.rawConfig["serviceName"] ?: node.rawConfig["service_name"] ?: "")
            )
            "httpupgrade" -> mapOf(
                "type" to "httpupgrade",
                "host" to (node.rawConfig["host"] ?: node.server),
                "path" to (node.rawConfig["path"] ?: "/")
            )
            "tcp", "raw", "none" -> null
            else -> null
        }
    }

    internal object Json {
        fun encode(value: Any?): String = when (value) {
            null -> "null"
            is String -> quote(value)
            is Number, is Boolean -> value.toString()
            is Map<*, *> -> value.entries.joinToString(separator = ",", prefix = "{", postfix = "}") {
                quote(it.key.toString()) + ":" + encode(it.value)
            }
            is Iterable<*> -> value.joinToString(separator = ",", prefix = "[", postfix = "]") { encode(it) }
            else -> quote(value.toString())
        }

        private fun quote(value: String): String = buildString {
            append('"')
            value.forEach { ch ->
                when (ch) {
                    '"' -> append("\\\"")
                    '\\' -> append("\\\\")
                    '\n' -> append("\\n")
                    '\r' -> append("\\r")
                    '\t' -> append("\\t")
                    else -> if (ch.code < 0x20) append("\\u%04x".format(ch.code)) else append(ch)
                }
            }
            append('"')
        }
    }
}
