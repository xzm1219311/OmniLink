package com.omnilink.data

enum class NodeProtocol {
    SHADOWSOCKS, SHADOWSOCKS_R, VMESS, VLESS, TROJAN,
    HYSTERIA, HYSTERIA2, TUIC, ANYTLS, MIERU,
    SOCKS4, SOCKS5, HTTP, HTTPS, WIREGUARD, OPENVPN,
    SSH, OPENCONNECT, SNELL, SHADOWTLS, UNKNOWN
}

data class Node(
    val id: String,
    val name: String,
    val protocol: NodeProtocol,
    val server: String,
    val port: Int,
    val status: String = "未测试",
    val rawUri: String? = null
)
