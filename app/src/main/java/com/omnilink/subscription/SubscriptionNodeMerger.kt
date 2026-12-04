package com.omnilink.subscription

import com.omnilink.data.Node

data class SubscriptionMergeResult(
    val nodes: List<Node>,
    val ownedCount: Int,
    val addedCount: Int,
    val claimedCount: Int
)

/** Replaces stale nodes from one source, claims matching manual nodes, and preserves other sources. */
object SubscriptionNodeMerger {
    fun merge(existing: List<Node>, incoming: List<Node>, sourceId: String): SubscriptionMergeResult {
        val incomingUnique = incoming.distinctBy { it.id }
        val incomingIds = incomingUnique.mapTo(mutableSetOf()) { it.id }
        val retained = existing.filterNot { it.rawConfig[SubscriptionUpdater.SOURCE_KEY] == sourceId }
        val retainedIds = retained.mapTo(mutableSetOf()) { it.id }

        var claimed = 0
        val incomingById = incomingUnique.associateBy { it.id }
        val retainedWithClaims = retained.map { node ->
            if (node.id in incomingIds && node.rawConfig[SubscriptionUpdater.SOURCE_KEY].isNullOrBlank()) {
                claimed += 1
                val refreshed = incomingById.getValue(node.id)
                refreshed.copy(
                    rawConfig = refreshed.rawConfig + (SubscriptionUpdater.SOURCE_KEY to sourceId)
                )
            } else {
                node
            }
        }
        val added = incomingUnique
            .filterNot { it.id in retainedIds }
            .map { it.copy(rawConfig = it.rawConfig + (SubscriptionUpdater.SOURCE_KEY to sourceId)) }
        val merged = retainedWithClaims + added
        return SubscriptionMergeResult(
            nodes = merged,
            ownedCount = merged.count { it.rawConfig[SubscriptionUpdater.SOURCE_KEY] == sourceId },
            addedCount = added.size,
            claimedCount = claimed
        )
    }

    fun detach(nodes: List<Node>, sourceId: String): List<Node> =
        nodes.map { node ->
            if (node.rawConfig[SubscriptionUpdater.SOURCE_KEY] == sourceId) {
                node.copy(rawConfig = node.rawConfig - SubscriptionUpdater.SOURCE_KEY)
            } else node
        }
}
