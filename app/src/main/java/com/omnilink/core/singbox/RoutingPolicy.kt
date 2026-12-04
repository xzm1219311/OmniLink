package com.omnilink.core.singbox

import java.net.IDN
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress

enum class RoutingMode { GLOBAL_PROXY, RULE, GLOBAL_DIRECT }
enum class RoutingAction { PROXY, DIRECT }
enum class RoutingMatchType { DOMAIN, DOMAIN_SUFFIX, IP_CIDR, PACKAGE_NAME }

data class RoutingRule(
    val matchType: RoutingMatchType,
    val value: String,
    val action: RoutingAction,
    val enabled: Boolean = true
)

data class RoutingPolicy(
    val mode: RoutingMode = RoutingMode.RULE,
    val customRules: List<RoutingRule> = emptyList(),
    val bypassPrivateNetworks: Boolean = true,
    val chinaDirect: Boolean = true
)

object SingBoxRoutingBuilder {
    fun build(policy: RoutingPolicy, proxyOutboundTag: String = "proxy"): Map<String, Any?> {
        val rules = mutableListOf<Map<String, Any?>>()
        rules += mapOf("protocol" to "dns", "action" to "hijack-dns")
        if (policy.mode == RoutingMode.RULE) {
            policy.customRules.filter { it.enabled }.forEach { rule ->
                val value = rule.value.trim()
                require(value.isNotEmpty()) { "分流规则内容不能为空" }
                val field = when (rule.matchType) {
                    RoutingMatchType.DOMAIN -> "domain"
                    RoutingMatchType.DOMAIN_SUFFIX -> "domain_suffix"
                    RoutingMatchType.IP_CIDR -> "ip_cidr"
                    RoutingMatchType.PACKAGE_NAME -> "package_name"
                }
                if (rule.matchType == RoutingMatchType.PACKAGE_NAME) {
                    require(value.matches(Regex("[A-Za-z0-9_]+(\\.[A-Za-z0-9_]+)+"))) {
                        "应用包名格式无效：$value"
                    }
                }
                if (rule.matchType == RoutingMatchType.IP_CIDR) {
                    require(validCidr(value)) { "IP/CIDR 格式无效：$value" }
                }
                val matchValue = when (rule.matchType) {
                    RoutingMatchType.DOMAIN, RoutingMatchType.DOMAIN_SUFFIX ->
                        domainToAscii(value, rule.matchType == RoutingMatchType.DOMAIN_SUFFIX)
                            ?: throw IllegalArgumentException("域名格式无效：$value")
                    else -> value
                }
                rules += mapOf(
                    field to listOf(matchValue),
                    "action" to "route",
                    "outbound" to if (rule.action == RoutingAction.PROXY) proxyOutboundTag else "direct"
                )
            }
            if (policy.bypassPrivateNetworks) {
                rules += mapOf("ip_is_private" to true, "action" to "route", "outbound" to "direct")
            }
            if (policy.chinaDirect) {
                rules += mapOf(
                    "rule_set" to listOf("geoip-cn", "geosite-cn"),
                    "action" to "route",
                    "outbound" to "direct"
                )
            }
        }

        val ruleSets = if (policy.mode == RoutingMode.RULE && policy.chinaDirect) {
            listOf(
                mapOf(
                    "type" to "remote", "tag" to "geosite-cn", "format" to "binary",
                    "url" to "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs",
                    "download_detour" to "direct", "update_interval" to "24h"
                ),
                mapOf(
                    "type" to "remote", "tag" to "geoip-cn", "format" to "binary",
                    "url" to "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs",
                    "download_detour" to "direct", "update_interval" to "24h"
                )
            )
        } else emptyList()

        return buildMap {
            put("auto_detect_interface", true)
            put("default_domain_resolver", "dns-direct")
            if (ruleSets.isNotEmpty()) put("rule_set", ruleSets)
            if (rules.isNotEmpty()) put("rules", rules)
            put("final", when (policy.mode) {
                RoutingMode.GLOBAL_PROXY, RoutingMode.RULE -> proxyOutboundTag
                RoutingMode.GLOBAL_DIRECT -> "direct"
            })
        }
    }

    private fun validCidr(value: String): Boolean {
        val parts = value.split("/")
        if (parts.size !in 1..2 || parts.any(String::isBlank)) return false
        val address = parts[0]
        val prefix = parts.getOrNull(1)?.toIntOrNull()
        if (parts.size == 2 && prefix == null) return false
        if (address.contains(':')) {
            if (!address.matches(Regex("[0-9a-fA-F:.]+"))) return false
            val parsed = runCatching { InetAddress.getByName(address) }.getOrNull()
            return parsed is Inet6Address && (prefix ?: 128) in 0..128
        }
        val octets = address.split(".")
        if (octets.size != 4 || octets.any { (it.toIntOrNull() ?: -1) !in 0..255 }) return false
        return (prefix ?: 32) in 0..32
    }

    private fun domainToAscii(value: String, allowLeadingDot: Boolean): String? {
        var domain = value.trim().removeSuffix(".")
        if (allowLeadingDot && domain.startsWith(".")) domain = domain.removePrefix(".")
        if (domain.isBlank() || domain.length > 253 || domain.any { it.isWhitespace() }) return null
        if (domain.contains('/') || domain.contains(':') || domain.contains('*') || domain.contains('@')) return null
        val ascii = runCatching { IDN.toASCII(domain, IDN.USE_STD3_ASCII_RULES) }.getOrNull() ?: return null
        if (ascii.length > 253) return null
        val labels = ascii.split(".")
        if (labels.any { label ->
                label.isEmpty() || label.length > 63 ||
                    !label.first().isLetterOrDigit() || !label.last().isLetterOrDigit() ||
                    label.any { !it.isLetterOrDigit() && it != '-' }
            }) return null
        return ascii.lowercase()
    }
}
