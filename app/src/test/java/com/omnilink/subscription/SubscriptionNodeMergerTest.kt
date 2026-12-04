package com.omnilink.subscription

import com.omnilink.data.Node
import com.omnilink.data.NodeProtocol
import org.junit.Assert.assertEquals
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
    }

    @Test fun claimsMatchingManualNodesWithoutDuplicatingThem() {
        val manual = node("existing")
        val merged = SubscriptionNodeMerger.merge(listOf(manual), listOf(manual.copy(name = "new name")), "sub-a")
        assertEquals(1, merged.nodes.size)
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

    @Test fun detachKeepsNodesButRemovesTheirSubscriptionOwnership() {
        val owned = node("owned", "sub-a")
        val other = node("other", "sub-b")
        val detached = SubscriptionNodeMerger.detach(listOf(owned, other), "sub-a")
        assertNull(detached.first().rawConfig[SubscriptionUpdater.SOURCE_KEY])
        assertEquals("sub-b", detached.last().rawConfig[SubscriptionUpdater.SOURCE_KEY])
    }
}
