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

    private fun profile(vararg hops: ChainHop) = ProxyChainProfile(hops = hops.toList())

    @Test fun buildsTwoHopAutoFailoverChain() {
        val nodes = listOf(node("a", "a.example"), node("b", "b.example"), node("c", "c.example"))
        val result = SingBoxChainConfigBuilder.build(nodes, profile(
            ChainHop("入口候选", listOf("a", "b")),
            ChainHop("出口候选", listOf("c"))
        ))
        assertTrue(result is SingBoxBuildResult.Success)
        val json = (result as SingBoxBuildResult.Success).json
        assertTrue(json.contains("\"type\":\"urltest\""))
        assertTrue(json.contains("\"tag\":\"chain-hop-1-auto\""))
        assertTrue(json.contains("\"tag\":\"chain-hop-2-auto\""))
        assertTrue(json.contains("\"detour\":\"chain-hop-1-auto\""))
        assertTrue(json.contains("\"final\":\"chain-hop-2-auto\""))
        assertTrue(json.contains("\"interrupt_exist_connections\":false"))
        assertTrue(json.contains("\"tag\":\"dns-remote\""))
        assertTrue(json.contains("\"detour\":\"chain-hop-2-auto\""))
        assertTrue(json.contains("\"domain_resolver\":\"dns-direct\""))
        assertTrue(json.contains("\"interval\":\"3m\""))
        assertTrue(json.contains("\"interval\":\"5m\""))
        assertTrue(json.contains("\"action\":\"hijack-dns\""))
    }

    @Test fun buildsThreeHopChainWithSequentialDetours() {
        val nodes = listOf(node("a", "a.example"), node("b", "b.example"), node("c", "c.example"))
        val result = SingBoxChainConfigBuilder.build(nodes, profile(
            ChainHop("第一跳", listOf("a")),
            ChainHop("第二跳", listOf("b")),
            ChainHop("第三跳", listOf("c"))
        ))
        assertTrue(result is SingBoxBuildResult.Success)
        val json = (result as SingBoxBuildResult.Success).json
        assertTrue(json.contains("\"detour\":\"chain-hop-1-auto\""))
        assertTrue(json.contains("\"detour\":\"chain-hop-2-auto\""))
        assertTrue(json.contains("\"final\":\"chain-hop-3-auto\""))
        assertTrue(json.contains("\"interval\":\"10m\""))
    }

    @Test fun buildsMaximumFiveHopChainWithSequentialDetours() {
        val nodes = (1..5).map { node("node-$it", "node-$it.example") }
        val hops = (1..5).map { index ->
            ChainHop("第 $index 跳", listOf("node-$index"))
        }
        val result = SingBoxChainConfigBuilder.build(nodes, ProxyChainProfile(hops = hops))
        assertTrue(result is SingBoxBuildResult.Success)
        val json = (result as SingBoxBuildResult.Success).json
        assertTrue(json.contains("\"final\":\"chain-hop-5-auto\""))
        assertTrue(json.contains("\"detour\":\"chain-hop-4-auto\""))
        assertTrue(json.contains("\"tag\":\"chain-hop-5-auto\""))
    }

    @Test fun appliesCustomProbeUrlIntervalAndTolerance() {
        val nodes = listOf(node("a", "a.example"), node("b", "b.example"))
        val custom = profile(
            ChainHop("入口", listOf("a")),
            ChainHop("出口", listOf("b"))
        ).copy(
            testUrl = "https://cp.cloudflare.com/generate_204",
            interval = "1m",
            tolerance = 125
        )
        val result = SingBoxChainConfigBuilder.build(nodes, custom)
        assertTrue(result is SingBoxBuildResult.Success)
        val json = (result as SingBoxBuildResult.Success).json
        assertTrue(json.contains("\"url\":\"https://cp.cloudflare.com/generate_204\""))
        assertTrue(json.contains("\"interval\":\"1m\""))
        assertTrue(json.contains("\"tolerance\":125"))
    }

    @Test fun rejectsUnsafeProbeUrls() {
        val nodes = listOf(node("a", "a.example"), node("b", "b.example"))
        val invalidUrls = listOf(
            "http://probe.example/204",
            "https:///missing-host",
            "https://user:pass@probe.example/204",
            "https://probe.example/204#fragment",
            "not a url"
        )
        invalidUrls.forEach { url ->
            val result = SingBoxChainConfigBuilder.build(
                nodes,
                profile(ChainHop("入口", listOf("a")), ChainHop("出口", listOf("b"))).copy(testUrl = url)
            )
            assertTrue("Expected URL to be rejected: $url", result is SingBoxBuildResult.Unsupported)
        }
    }

    @Test fun rejectsUnsupportedProbeIntervalAndTolerance() {
        val nodes = listOf(node("a", "a.example"), node("b", "b.example"))
        val base = profile(ChainHop("入口", listOf("a")), ChainHop("出口", listOf("b")))
        listOf(
            base.copy(interval = "15s"),
            base.copy(tolerance = -1),
            base.copy(tolerance = 0),
            base.copy(tolerance = 50),
            base.copy(tolerance = 0),
            base.copy(tolerance = 50),
            base.copy(tolerance = 1001),
            base.copy(name = " ")
        ).forEach { invalid ->
            assertTrue(
                SingBoxChainConfigBuilder.build(nodes, invalid) is SingBoxBuildResult.Unsupported
            )
        }
    }

    @Test fun rejectsInvalidCandidateGraph() {
        val nodes = listOf(node("a", "a.example"), node("b", "b.example"))
        val duplicateInSameHop = SingBoxChainConfigBuilder.build(nodes, profile(
            ChainHop("入口", listOf("a", "a")), ChainHop("出口", listOf("b"))
        ))
        assertTrue(duplicateInSameHop is SingBoxBuildResult.Unsupported)

        val blankId = SingBoxChainConfigBuilder.build(nodes, profile(
            ChainHop("入口", listOf("")), ChainHop("出口", listOf("b"))
        ))
        assertTrue(blankId is SingBoxBuildResult.Unsupported)

        val tooManyHops = SingBoxChainConfigBuilder.build(nodes, profile(
            ChainHop("1", listOf("a")), ChainHop("2", listOf("b")),
            ChainHop("3", listOf("c")), ChainHop("4", listOf("d")),
            ChainHop("5", listOf("e")), ChainHop("6", listOf("f"))
        ))
        assertTrue(tooManyHops is SingBoxBuildResult.Unsupported)
    }

    @Test fun rejectsSamePhysicalEndpointWithDifferentSubscriptionIdsAcrossHops() {
        val first = node("provider-a-id", "SAME.example")
        val duplicate = first.copy(id = "provider-b-id", name = "renamed", server = "same.example.")
        val result = SingBoxChainConfigBuilder.build(
            listOf(first, duplicate),
            profile(ChainHop("入口", listOf(first.id)), ChainHop("出口", listOf(duplicate.id)))
        )
        assertTrue(result is SingBoxBuildResult.Unsupported)
        assertTrue((result as SingBoxBuildResult.Unsupported).reason.contains("重复物理节点"))
    }

    @Test fun rejectsDuplicateNodeIdsInStoredNodeList() {
        val duplicate = node("a", "a.example")
        val result = SingBoxChainConfigBuilder.build(
            listOf(duplicate, duplicate.copy(server = "other.example")),
            profile(ChainHop("入口", listOf("a")), ChainHop("出口", listOf("b")))
        )
        assertTrue(result is SingBoxBuildResult.Unsupported)
    }

    @Test fun rejectsLessThanTwoHops() {
        val result = SingBoxChainConfigBuilder.build(listOf(node("a", "a.example")), profile(ChainHop("入口", listOf("a"))))
        assertTrue(result is SingBoxBuildResult.Unsupported)
    }

    @Test fun rejectsDuplicateNodeAcrossHops() {
        val n = node("a", "a.example")
        val result = SingBoxChainConfigBuilder.build(listOf(n), profile(ChainHop("入口", listOf("a")), ChainHop("出口", listOf("a"))))
        assertTrue(result is SingBoxBuildResult.Unsupported)
    }

    @Test fun rejectsUnknownNodeAndEmptyHop() {
        val missing = SingBoxChainConfigBuilder.build(emptyList(), profile(ChainHop("入口", listOf("missing")), ChainHop("出口", listOf("other"))))
        assertTrue(missing is SingBoxBuildResult.Unsupported)
        val empty = SingBoxChainConfigBuilder.build(emptyList(), profile(ChainHop("入口", emptyList()), ChainHop("出口", listOf("x"))))
        assertTrue(empty is SingBoxBuildResult.Unsupported)
    }
}
