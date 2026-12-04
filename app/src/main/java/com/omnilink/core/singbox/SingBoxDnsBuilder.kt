package com.omnilink.core.singbox

/** DNS split: node/probe and Chinese/local names resolve directly; other lookups use the active proxy chain. */
object SingBoxDnsBuilder {
    fun build(proxyOutboundTag: String): Map<String, Any?> = mapOf(
        "servers" to listOf(
            mapOf(
                "type" to "udp",
                "tag" to "dns-direct",
                "server" to "223.5.5.5",
                "server_port" to 53
            ),
            mapOf(
                "type" to "https",
                "tag" to "dns-remote",
                "server" to "1.1.1.1",
                "server_port" to 443,
                "path" to "/dns-query",
                "detour" to proxyOutboundTag
            )
        ),
        "rules" to listOf(
            mapOf(
                "domain_suffix" to listOf(".cn", ".lan", ".local", ".gstatic.com"),
                "action" to "route",
                "server" to "dns-direct"
            )
        ),
        "final" to "dns-remote",
        "strategy" to "prefer_ipv4"
    )
}
