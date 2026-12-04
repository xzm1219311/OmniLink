package com.omnilink.subscription

import com.omnilink.data.Node
import com.omnilink.data.NodeProtocol
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SubscriptionNodeMergerTest {
    private fun node(id: String, source: String? = null) = Node(
        id = id,
        name = id,
        protocol = NodeProtocol.VLESS,
        server = "$id.example",
        port = 443,
        rawConfig = source?.let { mapOf(SubscriptionUpdater.SOURCE_KEY to it) } ?: emptyMap()
    )

    @Test fun replacesStaleNodesOwnedByTheSameSubscription() {
        val old = listOf(node("old", "sub-a"), node("shared", "sub-b"))
        val merged = SubscriptionNodeMerger.merge(old, listOf(node("new")), "sub-a")
        assertTrue(merged.nodes.none { it.id == "old" })
        assertTrue(merged.nodes.any { it.id == "shared" })
        assertTrue(merged.nodes.any { it.id == "new" && it.rawConfig[SubscriptionUpdater.SOURCE_KEY] == "sub-a" })
        assertEquals(1, merged.ownedCount)
        assertEquals(1, merged.addedCount)
        assertEquals(0, merged.updatedCount)
    }

    @Test fun claimsMatchingManualNodesWithoutDuplicatingThem() {
        val manual = node("existing")
        val subscriptionVersion = manual.copy(
            name = "updated from subscription",
            server = "fresh.example",
            password = "fresh-password",
            rawConfig = mapOf("path" to "/new")
        )
        val merged = SubscriptionNodeMerger.merge(listOf(manual), listOf(subscriptionVersion), "sub-a")
        assertEquals(1, merged.nodes.size)
        assertEquals("updated from subscription", merged.nodes.single().name)
        assertEquals("fresh.example", merged.nodes.single().server)
        assertEquals("fresh-password", merged.nodes.single().password)
        assertEquals("/new", merged.nodes.single().rawConfig["path"])
        assertEquals("sub-a", merged.nodes.single().rawConfig[SubscriptionUpdater.SOURCE_KEY])
        assertEquals(1, merged.claimedCount)
        assertEquals(1, merged.ownedCount)
    }

    @Test fun preservesNodesOwnedByOtherSubscriptions() {
        val other = node("same", "sub-b")
        val merged = SubscriptionNodeMerger.merge(listOf(other), listOf(node("same")), "sub-a")
        assertEquals(1, merged.nodes.size)
        assertEquals("sub-b", merged.nodes.single().rawConfig[SubscriptionUpdater.SOURCE_KEY])
        assertEquals(0, merged.ownedCount)
    }

    @Test fun refreshesPreviouslyOwnedNodesAndCountsOnlyRealChanges() {
        val previous = node("stable", "sub-a").copy(name = "old label")
        val unchanged = node("same", "sub-a")
        val incoming = listOf(node("stable").copy(name = "new label"), node("same"))
        val merged = SubscriptionNodeMerger.merge(listOf(previous, unchanged), incoming, "sub-a")
        assertEquals(2, merged.ownedCount)
        assertEquals(0, merged.addedCount)
        assertEquals(1, merged.updatedCount)
        assertEquals(0, merged.claimedCount)
        assertEquals("new label", merged.nodes.first { it.id == "stable" }.name)
    }

    @Test fun keepsNodeStatusWhenSubscriptionConfigurationIsUnchanged() {
        val previous = node("stable", "sub-a").copy(status = "在线")
        val incoming = node("stable")
        val merged = SubscriptionNodeMerger.merge(listOf(previous), listOf(incoming), "sub-a")
        assertEquals(0, merged.updatedCount)
        assertEquals("在线", merged.nodes.single().status)
    }

    @Test fun partialRefreshPreservesPreviouslyOwnedNodes() {
        assertTrue(SubscriptionRefreshPolicy.shouldPreserveExisting(
            previousOwnedCount = 5, failedCount = 1, unsupportedSkippedCount = 0
        ))
        assertTrue(SubscriptionRefreshPolicy.shouldPreserveExisting(
            previousOwnedCount = 5, failedCount = 0, unsupportedSkippedCount = 2
        ))
    }

    @Test fun completeRefreshAndFirstImportAreNotBlocked() {
        assertFalse(SubscriptionRefreshPolicy.shouldPreserveExisting(
            previousOwnedCount = 5, failedCount = 0, unsupportedSkippedCount = 0
        ))
        assertFalse(SubscriptionRefreshPolicy.shouldPreserveExisting(
            previousOwnedCount = 0, failedCount = 2, unsupportedSkippedCount = 1
        ))
    }

    @Test fun detachKeepsNodesButRemovesTheirSubscriptionOwnership() {
        val owned = node("owned", "sub-a")
        val other = node("other", "sub-b")
        val detached = SubscriptionNodeMerger.detach(listOf(owned, other), "sub-a")
        assertNull(detached.first().rawConfig[SubscriptionUpdater.SOURCE_KEY])
        assertEquals("sub-b", detached.last().rawConfig[SubscriptionUpdater.SOURCE_KEY])
    }
}
