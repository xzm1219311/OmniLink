package com.omnilink.data

enum class NodeProtocol {
    SHADOWSOCKS, SHADOWSOCKS_R, VMESS, VLESS, TROJAN,
    HYSTERIA, HYSTERIA2, TUIC, ANYTLS, MIERU,
    SOCKS4, SOCKS5, HTTP, HTTPS, WIREGUARD, OPENVPN,
    SSH, OPENCONNECT, SNELL, SHADOWTLS, UNKNOWN
}

/**
 * Normalized proxy endpoint. rawConfig preserves source-specific fields so later
 * core adapters can implement protocol details without losing import data.
 */
data class Node(
    val id: String,
    val name: String,
    val protocol: NodeProtocol,
    val server: String,
    val port: Int,
    val username: String? = null,
    val password: String? = null,
    val cipher: String? = null,
    val uuid: String? = null,
    val alterId: Int? = null,
    val network: String? = null,
    val tls: Boolean = false,
    val sni: String? = null,
    val fingerprint: String? = null,
    val flow: String? = null,
    val udp: Boolean? = null,
    val rawUri: String? = null,
    val rawConfig: Map<String, String> = emptyMap(),
    val status: String = "未测试"
)
