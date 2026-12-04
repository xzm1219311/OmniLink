package com.omnilink.data

import android.content.Context
import com.omnilink.core.singbox.RoutingAction
import com.omnilink.core.singbox.RoutingMatchType
import com.omnilink.core.singbox.RoutingMode
import com.omnilink.core.singbox.RoutingPolicy
import com.omnilink.core.singbox.RoutingRule
import org.json.JSONArray
import org.json.JSONObject

class RoutingPolicyStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("omnilink_routing", Context.MODE_PRIVATE)

    fun load(): RoutingPolicy {
        val mode = runCatching {
            RoutingMode.valueOf(prefs.getString(KEY_MODE, RoutingMode.RULE.name).orEmpty())
        }.getOrDefault(RoutingMode.RULE)
        val customRules = runCatching {
            val array = JSONArray(prefs.getString(KEY_RULES, "[]").orEmpty())
            buildList {
                for (index in 0 until array.length()) {
                    val item = array.optJSONObject(index) ?: continue
                    val type = runCatching { RoutingMatchType.valueOf(item.optString("type")) }.getOrNull() ?: continue
                    val action = runCatching { RoutingAction.valueOf(item.optString("action")) }.getOrNull() ?: continue
                    val value = item.optString("value").takeIf(String::isNotBlank) ?: continue
                    add(RoutingRule(type, value, action, item.optBoolean("enabled", true)))
                }
            }
        }.getOrDefault(emptyList())
        return RoutingPolicy(
            mode = mode,
            customRules = customRules,
            bypassPrivateNetworks = prefs.getBoolean(KEY_PRIVATE, true),
            chinaDirect = prefs.getBoolean(KEY_CHINA, true)
        )
    }

    fun save(policy: RoutingPolicy) {
        val rules = JSONArray()
        policy.customRules.forEach { rule ->
            rules.put(JSONObject()
                .put("type", rule.matchType.name)
                .put("value", rule.value)
                .put("action", rule.action.name)
                .put("enabled", rule.enabled))
        }
        prefs.edit()
            .putString(KEY_MODE, policy.mode.name)
            .putString(KEY_RULES, rules.toString())
            .putBoolean(KEY_PRIVATE, policy.bypassPrivateNetworks)
            .putBoolean(KEY_CHINA, policy.chinaDirect)
            .apply()
    }

    companion object {
        private const val KEY_MODE = "routing_mode"
        private const val KEY_RULES = "custom_rules"
        private const val KEY_PRIVATE = "bypass_private_networks"
        private const val KEY_CHINA = "china_direct"
    }
}
