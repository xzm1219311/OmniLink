package com.omnilink.core.singbox

import com.omnilink.data.Node
import java.net.URI

/** Builds a multi-hop chain. Each hop is a urltest pool; later hops dial through the prior selected pool. */
object SingBoxChainConfigBuilder {
    fun build(nodes: List<Node>, profile: ProxyChainProfile, routingPolicy: RoutingPolicy = RoutingPolicy()): SingBoxBuildResult {
        ProxyChainProfileValidator.validate(profile)?.let { return SingBoxBuildResult.Unsupported(it) }
        if (nodes.map { it.id }.toSet().size != nodes.size) {
            return SingBoxBuildResult.Unsupported("节点列表包含重复 ID，请先清理节点数据")
        }

        val nodeById = nodes.associateBy { it.id }
        val outbounds = mutableListOf<Map<String, Any?>>()
        val seenEndpoints = mutableMapOf<String, String>()
        var previousGroup: String? = null

        profile.hops.forEachIndexed { hopIndex, hop ->
            val candidateTags = mutableListOf<String>()
            hop.candidateNodeIds.forEachIndexed { candidateIndex, nodeId ->
                val node = nodeById[nodeId] ?: return SingBoxBuildResult.Unsupported("找不到链路节点：$nodeId")
                val endpointKey = endpointIdentity(node)
                val previousName = seenEndpoints.putIfAbsent(endpointKey, node.name)
                if (previousName != null) {
                    return SingBoxBuildResult.Unsupported(
                        "检测到重复物理节点：$previousName / ${node.name}（${node.server}:${node.port}），不能重复放入同一条链的不同候选"
                    )
                }
                val tag = "chain-hop-${hopIndex + 1}-node-${candidateIndex + 1}"
                val outbound = when (val built = SingBoxConfigBuilder.buildOutbound(node, tag)) {
                    is SingBoxConfigBuilder.OutboundResult.Ready -> built.value.toMutableMap()
                    is SingBoxConfigBuilder.OutboundResult.Unsupported -> return SingBoxBuildResult.Unsupported("${node.name}：${built.reason}")
                }
                // Resolve every proxy-server hostname outside the chain it is needed to establish.
                outbound["domain_resolver"] = "dns-direct"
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
                "interval" to profile.intervalForHop(hopIndex),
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

    /** Identity ignores subscription-generated IDs and display names. */
    private fun endpointIdentity(node: Node): String = listOf(
        node.protocol.name,
        node.server.trim().trimEnd('.').lowercase(),
        node.port.toString(),
        node.username.orEmpty(),
        node.password.orEmpty(),
        node.uuid.orEmpty(),
        node.cipher.orEmpty()
    ).joinToString("\u0000")
}
