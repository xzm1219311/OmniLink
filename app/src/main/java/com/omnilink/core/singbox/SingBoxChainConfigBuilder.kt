package com.omnilink.core.singbox

import com.omnilink.data.Node
import java.net.URI

/** Builds a multi-hop chain. Each hop is a urltest group; later hops dial through the prior selected group. */
object SingBoxChainConfigBuilder {
    fun build(nodes: List<Node>, profile: ProxyChainProfile, routingPolicy: RoutingPolicy = RoutingPolicy()): SingBoxBuildResult {
        ProxyChainProfileValidator.validate(profile)?.let { return SingBoxBuildResult.Unsupported(it) }
        if (nodes.map { it.id }.toSet().size != nodes.size) {
            return SingBoxBuildResult.Unsupported("节点列表包含重复 ID，请先清理节点数据")
        }

        val nodeById = nodes.associateBy { it.id }
        val outbounds = mutableListOf<Map<String, Any?>>()
        var previousGroup: String? = null

        profile.hops.forEachIndexed { hopIndex, hop ->
            val candidateTags = mutableListOf<String>()
            hop.candidateNodeIds.forEachIndexed { candidateIndex, nodeId ->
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
                "type" to "urltest",
                "tag" to groupTag,
                "outbounds" to candidateTags,
                "url" to profile.testUrl.trim(),
                "interval" to profile.interval,
                "tolerance" to profile.tolerance,
                "interrupt_exist_connections" to profile.interruptExistingConnections
            )
            previousGroup = groupTag
        }

        val finalTag = previousGroup ?: return SingBoxBuildResult.Unsupported("链路配置为空")
        val route = runCatching { SingBoxRoutingBuilder.build(routingPolicy, finalTag) }
            .getOrElse { return SingBoxBuildResult.Unsupported("路由规则无效：${it.message ?: "请检查规则内容"}") }
        outbounds += mapOf("type" to "direct", "tag" to "direct")
        val root = linkedMapOf<String, Any?>(
            "log" to mapOf("level" to "info"),
            "inbounds" to listOf(mapOf(
                "type" to "tun",
                "tag" to "tun-in",
                "interface_name" to "omnilink-tun",
                "address" to listOf("172.19.0.1/30", "fdfe:dcba:9876::1/126"),
                "mtu" to 9000,
                "auto_route" to true,
                "strict_route" to true,
                "stack" to "mixed"
            )),
            "outbounds" to outbounds,
            "dns" to SingBoxDnsBuilder.build(
                finalTag,
                URI(profile.testUrl.trim()).host,
                routingPolicy.mode != RoutingMode.GLOBAL_DIRECT,
                routingPolicy.mode == RoutingMode.RULE && routingPolicy.chinaDirect
            ),
            "route" to route
        )
        return SingBoxBuildResult.Success(SingBoxConfigBuilder.Json.encode(root))
    }
}
