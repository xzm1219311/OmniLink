package com.omnilink.subscription

import com.omnilink.data.Node

data class SubscriptionMergeResult(
    val nodes: List<Node>,
    val ownedCount: Int,
    val addedCount: Int,
    val updatedCount: Int,
    val claimedCount: Int
)

/** Replaces stale nodes from one source, claims matching manual nodes, and preserves other sources. */
object SubscriptionNodeMerger {
    fun merge(existing: List<Node>, incoming: List<Node>, sourceId: String): SubscriptionMergeResult {
        val incomingUnique = incoming.distinctBy { it.id }
        val incomingIds = incomingUnique.mapTo(mutableSetOf()) { it.id }
        val existingIds = existing.mapTo(mutableSetOf()) { it.id }
        val previousOwned = existing
            .filter { it.rawConfig[SubscriptionUpdater.SOURCE_KEY] == sourceId }
            .associateBy { it.id }
        val retained = existing.filterNot { it.rawConfig[SubscriptionUpdater.SOURCE_KEY] == sourceId }
        val retainedIds = retained.mapTo(mutableSetOf()) { it.id }

        fun hasSameConfig(previous: Node, incoming: Node): Boolean =
            previous.copy(
                status = incoming.status,
                rawConfig = previous.rawConfig - SubscriptionUpdater.SOURCE_KEY
            ) == incoming

        val updated = incomingUnique.count { incoming ->
            previousOwned[incoming.id]?.let { previous -> !hasSameConfig(previous, incoming) } == true
        }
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
            .map { incoming ->
                val previous = previousOwned[incoming.id]
                val status = if (previous != null && hasSameConfig(previous, incoming)) {
                    previous.status
                } else {
                    incoming.status
                }
                incoming.copy(
                    status = status,
                    rawConfig = incoming.rawConfig + (SubscriptionUpdater.SOURCE_KEY to sourceId)
                )
            }
        val merged = retainedWithClaims + added
        return SubscriptionMergeResult(
            nodes = merged,
            ownedCount = merged.count { it.rawConfig[SubscriptionUpdater.SOURCE_KEY] == sourceId },
            addedCount = incomingUnique.count { it.id !in existingIds },
            updatedCount = updated,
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
