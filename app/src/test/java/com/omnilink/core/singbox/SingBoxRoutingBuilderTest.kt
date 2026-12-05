package com.omnilink.core.singbox

import org.junit.Assert.*
import org.junit.Test

class SingBoxRoutingBuilderTest {
    @Test fun ruleModeDefaultsToProxyAndRoutesChinaAndPrivateDirect() {
        val route = SingBoxRoutingBuilder.build(RoutingPolicy())
        assertEquals("proxy", route["final"])
        val rules = route["rules"] as List<*>
        assertTrue(rules.any { (it as Map<*, *>)["ip_is_private"] == true })
        assertTrue(rules.any { (it as Map<*, *>)["rule_set"] == listOf("geoip-cn", "geosite-cn") })
        val ruleSets = route["rule_set"] as List<*>
        assertEquals(2, ruleSets.size)
        ruleSets.forEach { raw ->
            val ruleSet = raw as Map<*, *>
            assertEquals("local", ruleSet["type"])
            assertEquals("binary", ruleSet["format"])
            assertTrue((ruleSet["path"] as String).startsWith(SingBoxRoutingBuilder.LOCAL_RULE_SET_PATH_PREFIX))
            assertFalse(ruleSet.containsKey("url"))
            assertFalse(ruleSet.containsKey("download_detour"))
        }
    }

    @Test fun defaultChinaDirectConfigHasNoGitHubRawRuleSetDependency() {
        val route = SingBoxRoutingBuilder.build(RoutingPolicy())
        val json = SingBoxConfigBuilder.Json.encode(route)
        assertFalse(json.contains("raw.githubusercontent.com"))
        assertTrue(json.contains("geosite-cn.srs"))
        assertTrue(json.contains("geoip-cn.srs"))
    }

    @Test fun globalModesSetTheirFinalOutboundWithoutRuleSets() {
        val proxy = SingBoxRoutingBuilder.build(RoutingPolicy(mode = RoutingMode.GLOBAL_PROXY))
        val direct = SingBoxRoutingBuilder.build(RoutingPolicy(mode = RoutingMode.GLOBAL_DIRECT))
        assertEquals("proxy", proxy["final"])
        assertEquals("direct", direct["final"])
        assertFalse(proxy.containsKey("rule_set"))
        val directRules = direct["rules"] as List<*>
        assertEquals(1, directRules.size)
        assertEquals("hijack-dns", (directRules[0] as Map<*, *>)["action"])
    }

    @Test fun customRulesArePlacedBeforeDefaultRules() {
        val rules = SingBoxRoutingBuilder.build(RoutingPolicy(customRules = listOf(
            RoutingRule(RoutingMatchType.DOMAIN_SUFFIX, "example.com", RoutingAction.DIRECT),
            RoutingRule(RoutingMatchType.PACKAGE_NAME, "com.example.app", RoutingAction.PROXY)
        )))["rules"] as List<*>
        assertEquals("hijack-dns", (rules[0] as Map<*, *>)["action"])
        assertEquals(listOf("example.com"), (rules[1] as Map<*, *>)["domain_suffix"])
        assertEquals(listOf("com.example.app"), (rules[2] as Map<*, *>)["package_name"])
    }

    @Test fun invalidPackageAndCidrAreRejected() {
        assertThrows(IllegalArgumentException::class.java) {
            SingBoxRoutingBuilder.build(RoutingPolicy(customRules = listOf(
                RoutingRule(RoutingMatchType.PACKAGE_NAME, "bad package", RoutingAction.DIRECT)
            )))
        }
        assertThrows(IllegalArgumentException::class.java) {
            SingBoxRoutingBuilder.build(RoutingPolicy(customRules = listOf(
                RoutingRule(RoutingMatchType.IP_CIDR, "999.1.1.1/99", RoutingAction.DIRECT)
            )))
        }
    }

    @Test fun dnsHijackingAndResolverAreAlwaysConfigured() {
        val route = SingBoxRoutingBuilder.build(RoutingPolicy(), "chain-hop-2-auto")
        assertEquals("dns-direct", route["default_domain_resolver"])
        val rules = route["rules"] as List<*>
        assertEquals(mapOf("protocol" to "dns", "action" to "hijack-dns"), rules.first())
    }

    @Test fun invalidDomainAndIpv6CidrRulesAreRejected() {
        val invalidValues = listOf(
            RoutingRule(RoutingMatchType.DOMAIN, "bad domain", RoutingAction.DIRECT),
            RoutingRule(RoutingMatchType.DOMAIN_SUFFIX, "https://example.com", RoutingAction.DIRECT),
            RoutingRule(RoutingMatchType.IP_CIDR, "2001:::1/64", RoutingAction.DIRECT),
            RoutingRule(RoutingMatchType.IP_CIDR, "2001:db8::1/129", RoutingAction.DIRECT),
            RoutingRule(RoutingMatchType.IP_CIDR, "localhost", RoutingAction.DIRECT)
        )
        invalidValues.forEach { rule ->
            assertThrows(IllegalArgumentException::class.java) {
                SingBoxRoutingBuilder.build(RoutingPolicy(customRules = listOf(rule)))
            }
        }
    }

    @Test fun acceptsValidIpv6AndInternationalizedDomainRules() {
        val route = SingBoxRoutingBuilder.build(RoutingPolicy(customRules = listOf(
            RoutingRule(RoutingMatchType.IP_CIDR, "2001:db8::/32", RoutingAction.PROXY),
            RoutingRule(RoutingMatchType.DOMAIN_SUFFIX, "例子.测试", RoutingAction.DIRECT)
        )))
        val rules = route["rules"] as List<*>
        assertTrue(rules.any { (it as Map<*, *>)["ip_cidr"] == listOf("2001:db8::/32") })
        assertTrue(rules.any {
            (it as Map<*, *>)["domain_suffix"] == listOf(java.net.IDN.toASCII("例子.测试").lowercase())
        })
    }

    @Test fun disabledRulesAreIgnored() {
        val rules = SingBoxRoutingBuilder.build(RoutingPolicy(customRules = listOf(
            RoutingRule(RoutingMatchType.DOMAIN, "ignored.example", RoutingAction.DIRECT, false)
        )))["rules"] as List<*>
        assertFalse(rules.any { (it as Map<*, *>)["domain"] != null })
    }
}
