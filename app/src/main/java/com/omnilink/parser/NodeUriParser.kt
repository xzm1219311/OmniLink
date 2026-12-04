package com.omnilink.parser

import com.omnilink.data.Node
import com.omnilink.data.NodeProtocol
import java.net.URI

/** Conservative first-pass parser. Unsupported or ambiguous formats are rejected. */
object NodeUriParser {
    fun parse(input: String): Result<Node> = runCatching {
        val raw = input.trim()
        require(raw.isNotEmpty()) { "URI 不能为空" }
        val uri = URI(raw)
        val scheme = uri.scheme?.lowercase() ?: error("缺少协议 scheme")
        val protocol = when (scheme) {
            "socks", "socks5" -> NodeProtocol.SOCKS5
            "socks4" -> NodeProtocol.SOCKS4
            "http" -> NodeProtocol.HTTP
            "https" -> NodeProtocol.HTTPS
            "trojan" -> NodeProtocol.TROJAN
            "vless" -> NodeProtocol.VLESS
            "vmess" -> NodeProtocol.VMESS
            "ss" -> NodeProtocol.SHADOWSOCKS
            "ssr" -> NodeProtocol.SHADOWSOCKS_R
            "hysteria" -> NodeProtocol.HYSTERIA
            "hysteria2", "hy2" -> NodeProtocol.HYSTERIA2
            "tuic" -> NodeProtocol.TUIC
            "anytls" -> NodeProtocol.ANYTLS
            "mieru" -> NodeProtocol.MIERU
            "wireguard" -> NodeProtocol.WIREGUARD
            "ssh" -> NodeProtocol.SSH
            "snell" -> NodeProtocol.SNELL
            "shadowtls" -> NodeProtocol.SHADOWTLS
            else -> NodeProtocol.UNKNOWN
        }
        require(protocol != NodeProtocol.UNKNOWN) { "暂不支持的 URI 协议：$scheme" }
        val host = uri.host ?: error("无法解析服务器地址")
        val port = uri.port.takeIf { it in 1..65535 } ?: 0
        Node(
            id = "${protocol.name.lowercase()}-${host.hashCode()}-$port",
            name = uri.fragment?.takeIf { it.isNotBlank() } ?: host,
            protocol = protocol, server = host, port = port, rawUri = raw
        )
    }
}
