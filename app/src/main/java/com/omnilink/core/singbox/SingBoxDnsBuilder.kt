package com.omnilink.core.singbox

/** DNS split: node/probe and Chinese/local names resolve directly; other lookups use the active proxy chain. */
object SingBoxDnsBuilder {
    fun build(proxyOutboundTag: String, probeHost: String? = null, useProxyForDefault: Boolean = true, directChinaDomains: Boolean = true): Map<String, Any?> {
        val rules = mutableListOf<Map<String, Any?>>()
        probeHost?.takeIf(String::isNotBlank)?.let { host ->
            rules += mapOf(
                "domain" to listOf(host),
                "action" to "route",
                "server" to "dns-direct"
            )
        }
        val directSuffixes = buildList {
            if (directChinaDomains) add(".cn")
            add(".lan")
            add(".local")
        }
        rules += mapOf(
            "domain_suffix" to directSuffixes,
            "action" to "route",
            "server" to "dns-direct"
        )
        return mapOf(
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
            "rules" to rules,
            "final" to if (useProxyForDefault) "dns-remote" else "dns-direct",
            "strategy" to "prefer_ipv4"
        )
    }
}
