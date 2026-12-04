package com.omnilink.core.singbox

import java.net.URI

/** Rejects unsafe or ambiguous auto-selection profiles before any sing-box JSON is emitted. */
object ProxyChainProfileValidator {
    private val supportedIntervals = setOf("30s", "1m", "3m", "5m", "10m")

    fun validate(profile: ProxyChainProfile): String? {
        if (profile.name.isBlank()) return "链路名称不能为空"
        if (profile.hops.size !in 2..5) return "自动链目前支持 2–5 跳"
        val testUri = runCatching { URI(profile.testUrl.trim()) }.getOrNull()
            ?: return "测速地址格式无效"
        if (!testUri.scheme.equals("https", ignoreCase = true) ||
            testUri.host.isNullOrBlank() ||
            testUri.rawUserInfo != null ||
            testUri.rawFragment != null) {
            return "测速地址必须是有效的 HTTPS 地址，且不能包含账号信息或片段"
        }
        if (profile.interval !in supportedIntervals) return "测速间隔仅支持 30s、1m、3m、5m、10m"
        if (profile.tolerance !in 0..1000) return "切换容差必须在 0–1000ms"

        val seen = mutableSetOf<String>()
        profile.hops.forEachIndexed { index, hop ->
            if (hop.name.isBlank()) return "第 ${index + 1} 跳名称不能为空"
            if (hop.candidateNodeIds.isEmpty()) return "第 ${index + 1} 跳没有候选节点"
            if (hop.candidateNodeIds.size > 20) return "第 ${index + 1} 跳最多允许 20 个候选节点"
            hop.candidateNodeIds.forEach { nodeId ->
                if (nodeId.isBlank()) return "第 ${index + 1} 跳包含空节点 ID"
                if (!seen.add(nodeId)) return "同一个节点不能重复放入多跳候选：$nodeId"
            }
        }
        return null
    }
}
