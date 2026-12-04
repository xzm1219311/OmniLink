package com.omnilink.core.singbox

import com.omnilink.data.Node

/** Builds a real multi-hop chain. Each hop is a urltest group, later candidates dial through the prior group. */
object SingBoxChainConfigBuilder {
    fun build(nodes: List<Node>, profile: ProxyChainProfile, routingPolicy: RoutingPolicy = RoutingPolicy()): SingBoxBuildResult {
        if (profile.hops.size < 2) return SingBoxBuildResult.Unsupported("链式代理至少需要两跳")
        if (!profile.testUrl.startsWith("https://") || profile.testUrl.isBlank()) return SingBoxBuildResult.Unsupported("测速地址必须是有效的 HTTPS URL")
        if (profile.interval !in setOf("30s", "1m", "3m", "5m", "10m")) return SingBoxBuildResult.Unsupported("测速间隔仅支持 30s、1m、3m、5m、10m")
        if (profile.tolerance !in 0..1000) return SingBoxBuildResult.Unsupported("切换容差必须在 0–1000ms")

        val nodeById = nodes.associateBy { it.id }
        val seen = mutableSetOf<String>()
        val outbounds = mutableListOf<Map<String, Any?>>()
        var previousGroup: String? = null

        profile.hops.forEachIndexed { hopIndex, hop ->
            val ids = hop.candidateNodeIds.distinct()
            if (ids.isEmpty()) return SingBoxBuildResult.Unsupported("第 ${hopIndex + 1} 跳没有候选节点")
            val candidateTags = mutableListOf<String>()
            ids.forEachIndexed { candidateIndex, nodeId ->
                if (!seen.add(nodeId)) return SingBoxBuildResult.Unsupported("同一个节点不能重复放入多跳候选：$nodeId")
                val node = nodeById[nodeId] ?: return SingBoxBuildResult.Unsupported("找不到链路节点：$nodeId")
                val tag = "chain-hop-${hopIndex + 1}-node-${candidateIndex + 1}"
                val outbound = when (val built = SingBoxConfigBuilder.buildOutbound(node, tag)) {
                    is SingBoxConfigBuilder.OutboundResult.Ready -> built.value.toMutableMap()
                    is SingBoxConfigBuilder.OutboundResult.Unsupported -> return SingBoxBuildResult.Unsupported("${node.name}：${built.reason}")
                }
                previousGroup?.let { outbound["detour"] = it }
                outbounds += outbound
                candidateTags += tag
            }
            val groupTag = "chain-hop-${hopIndex + 1}-auto"
            outbounds += mapOf(
                "type" to "urltest", "tag" to groupTag, "outbounds" to candidateTags,
                "url" to profile.testUrl, "interval" to profile.interval,
                "tolerance" to profile.tolerance,
                "interrupt_exist_connections" to profile.interruptExistingConnections
            )
            previousGroup = groupTag
        }

        val finalTag = previousGroup ?: return SingBoxBuildResult.Unsupported("链路配置为空")
        outbounds += mapOf("type" to "direct", "tag" to "direct")
        val root = linkedMapOf<String, Any?>(
            "log" to mapOf("level" to "info"),
            "inbounds" to listOf(mapOf(
                "type" to "tun", "tag" to "tun-in", "interface_name" to "omnilink-tun",
                "address" to listOf("172.19.0.1/30", "fdfe:dcba:9876::1/126"),
                "mtu" to 9000, "auto_route" to true, "strict_route" to true, "stack" to "mixed"
            )),
            "outbounds" to outbounds,
            "route" to SingBoxRoutingBuilder.build(routingPolicy, finalTag)
        )
        return SingBoxBuildResult.Success(SingBoxConfigBuilder.Json.encode(root))
    }
}
