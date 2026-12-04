package com.omnilink.core.singbox

import com.omnilink.data.Node
import com.omnilink.data.NodeProtocol
import org.junit.Assert.*
import org.junit.Test

class SingBoxChainConfigBuilderTest {
    private fun node(id: String, host: String) = Node(
        id = id, name = id, protocol = NodeProtocol.VLESS, server = host, port = 443,
        uuid = "123e4567-e89b-12d3-a456-426614174000", tls = true
    )

    @Test fun buildsTwoHopAutoFailoverChain() {
        val nodes = listOf(node("a", "a.example"), node("b", "b.example"), node("c", "c.example"))
        val profile = ProxyChainProfile(hops = listOf(ChainHop("入口候选", listOf("a", "b")), ChainHop("出口候选", listOf("c"))))
        val result = SingBoxChainConfigBuilder.build(nodes, profile)
        assertTrue(result is SingBoxBuildResult.Success)
        val json = (result as SingBoxBuildResult.Success).json
        assertTrue(json.contains("\\"type\\":\\"urltest\\""))
        assertTrue(json.contains("\\"tag\\":\\"chain-hop-1-auto\\""))
        assertTrue(json.contains("\\"tag\\":\\"chain-hop-2-auto\\""))
        assertTrue(json.contains("\\"detour\\":\\"chain-hop-1-auto\\""))
        assertTrue(json.contains("\\"final\\":\\"chain-hop-2-auto\\""))
        assertTrue(json.contains("\\"interrupt_exist_connections\\":true"))
    }

    @Test fun rejectsLessThanTwoHops() {
        val result = SingBoxChainConfigBuilder.build(listOf(node("a", "a.example")), ProxyChainProfile(hops = listOf(ChainHop("入口", listOf("a")))))
        assertTrue(result is SingBoxBuildResult.Unsupported)
    }

    @Test fun rejectsDuplicateNodeAcrossHops() {
        val n = node("a", "a.example")
        val result = SingBoxChainConfigBuilder.build(listOf(n), ProxyChainProfile(hops = listOf(ChainHop("入口", listOf("a")), ChainHop("出口", listOf("a")))))
        assertTrue(result is SingBoxBuildResult.Unsupported)
    }

    @Test fun rejectsUnknownNodeAndEmptyHop() {
        val missing = SingBoxChainConfigBuilder.build(emptyList(), ProxyChainProfile(hops = listOf(ChainHop("入口", listOf("missing")), ChainHop("出口", listOf("other")))))
        assertTrue(missing is SingBoxBuildResult.Unsupported)
        val empty = SingBoxChainConfigBuilder.build(emptyList(), ProxyChainProfile(hops = listOf(ChainHop("入口", emptyList()), ChainHop("出口", listOf("x")))))
        assertTrue(empty is SingBoxBuildResult.Unsupported)
    }
}
