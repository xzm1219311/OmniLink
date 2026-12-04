package com.omnilink.core.singbox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SingBoxDnsBuilderTest {
    @Test fun routesRemoteDnsThroughTheSelectedProxyChain() {
        val dns = SingBoxDnsBuilder.build("chain-hop-2-auto", "probe.example")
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

    @Test fun resolvesOnlyProbeAndLocalDomainsDirectlyToAvoidUrltestBootstrapLoop() {
        val dns = SingBoxDnsBuilder.build("chain-hop-2-auto", "probe.example")
        val rules = dns["rules"] as List<*>
        val probe = rules[0] as Map<*, *>
        val local = rules[1] as Map<*, *>
        assertEquals(listOf("probe.example"), probe["domain"])
        assertEquals("dns-direct", probe["server"])
        val suffixes = local["domain_suffix"] as List<*>
        assertTrue(".cn" in suffixes)
        assertTrue(".lan" in suffixes)
        assertTrue(".local" in suffixes)
        assertEquals("dns-direct", local["server"])
    }

    @Test fun disablingChinaDirectRoutesCnDnsThroughProxyResolver() {
        val dns = SingBoxDnsBuilder.build("proxy", directChinaDomains = false)
        val rules = dns["rules"] as List<*>
        val localRule = rules.single() as Map<*, *>
        val suffixes = localRule["domain_suffix"] as List<*>
        assertTrue(".cn" !in suffixes)
        assertTrue(".lan" in suffixes)
        assertTrue(".local" in suffixes)
    }

    @Test fun globalDirectModeUsesDirectDnsAsItsFinalResolver() {
        val dns = SingBoxDnsBuilder.build("proxy", useProxyForDefault = false)
        assertEquals("dns-direct", dns["final"])
    }

    @Test fun singleNodeConfigCanUseDefaultDnsWithoutProbeRule() {
        val dns = SingBoxDnsBuilder.build("proxy")
        val rules = dns["rules"] as List<*>
        assertEquals(1, rules.size)
        assertEquals("dns-direct", (rules.single() as Map<*, *>)["server"])
    }
}
