package com.omnilink.core.singbox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SingBoxDnsBuilderTest {
    @Test fun routesRemoteDnsThroughTheSelectedProxyChain() {
        val dns = SingBoxDnsBuilder.build("chain-hop-2-auto")
        val servers = dns["servers"] as List<*>
        val direct = servers[0] as Map<*, *>
        val remote = servers[1] as Map<*, *>
        assertEquals("udp", direct["type"])
        assertEquals("223.5.5.5", direct["server"])
        assertEquals("https", remote["type"])
        assertEquals("1.1.1.1", remote["server"])
        assertEquals("chain-hop-2-auto", remote["detour"])
        assertEquals("dns-remote", dns["final"])
        assertEquals("prefer_ipv4", dns["strategy"])
    }

    @Test fun resolvesProbeAndLocalDomainsDirectlyToAvoidUrltestBootstrapLoop() {
        val dns = SingBoxDnsBuilder.build("chain-hop-2-auto")
        val rules = dns["rules"] as List<*>
        val rule = rules.single() as Map<*, *>
        val suffixes = rule["domain_suffix"] as List<*>
        assertTrue(".gstatic.com" in suffixes)
        assertTrue(".cn" in suffixes)
        assertEquals("dns-direct", rule["server"])
    }
}
