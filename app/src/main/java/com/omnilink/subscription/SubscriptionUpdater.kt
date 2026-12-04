package com.omnilink.subscription

import android.content.Context
import com.omnilink.data.NodeStore
import com.omnilink.data.SubscriptionProfile
import com.omnilink.data.SubscriptionStore
import com.omnilink.parser.SubscriptionFetcher
import com.omnilink.parser.SubscriptionParser
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

sealed interface SubscriptionRefreshResult {
    data class Success(
        val profile: SubscriptionProfile,
        val importedCount: Int,
        val skippedCount: Int,
        val failedCount: Int
    ) : SubscriptionRefreshResult

    data class Failure(val reason: String) : SubscriptionRefreshResult
}

object SubscriptionUpdater {
    const val SOURCE_KEY = "_omnilink_subscription_id"

    suspend fun refresh(context: Context, profile: SubscriptionProfile): SubscriptionRefreshResult =
        withContext(Dispatchers.IO) {
            val content = SubscriptionFetcher.fetch(profile.url).getOrElse {
                return@withContext SubscriptionRefreshResult.Failure(it.message ?: "订阅下载失败")
            }
            val parsed = SubscriptionParser.parse(content)
            if (parsed.nodes.isEmpty()) {
                return@withContext SubscriptionRefreshResult.Failure(
                    "没有解析到可用节点；已保留上次节点。跳过 ${parsed.skippedCount}，错误 ${parsed.failedCount}"
                )
            }

            val nodeStore = NodeStore(context)
            val existingNodes = nodeStore.load()
            val previousOwnedCount = existingNodes.count {
                it.rawConfig[SOURCE_KEY] == profile.id
            }
            val unsupportedSkippedCount = parsed.skipped.count {
                it.reason.startsWith("协议 ")
            }
            if (SubscriptionRefreshPolicy.shouldPreserveExisting(
                    previousOwnedCount = previousOwnedCount,
                    failedCount = parsed.failedCount,
                    unsupportedSkippedCount = unsupportedSkippedCount
                )) {
                return@withContext SubscriptionRefreshResult.Failure(
                    "订阅解析不完整：错误 ${parsed.failedCount}，不支持协议 ${unsupportedSkippedCount}；已保留上次的 ${previousOwnedCount} 个节点"
                )
            }
            val merged = SubscriptionNodeMerger.merge(existingNodes, parsed.nodes, profile.id)
            if (merged.ownedCount == 0) {
                return@withContext SubscriptionRefreshResult.Failure(
                    "订阅节点均已存在于其他来源；未改动现有节点"
                )
            }

            nodeStore.save(merged.nodes)
            val changedCount = merged.addedCount + merged.updatedCount + merged.claimedCount
            val refreshedProfile = profile.copy(
                lastUpdatedAt = System.currentTimeMillis(),
                lastStatus = "更新成功：管理 ${merged.ownedCount} 个节点；新增 ${merged.addedCount}；更新 ${merged.updatedCount}；接管 ${merged.claimedCount}；跳过 ${parsed.skippedCount}；错误 ${parsed.failedCount}",
                lastNodeCount = merged.ownedCount
            )
            SubscriptionStore(context).update(refreshedProfile)
            SubscriptionRefreshResult.Success(refreshedProfile, changedCount, parsed.skippedCount, parsed.failedCount)
        }

    fun markFailure(context: Context, profile: SubscriptionProfile, reason: String) {
        SubscriptionStore(context).update(profile.copy(lastUpdatedAt = System.currentTimeMillis(), lastStatus = "更新失败：$reason"))
    }
}
/** Prevents a partial refresh from deleting previously working nodes. */
internal object SubscriptionRefreshPolicy {
    fun shouldPreserveExisting(
        previousOwnedCount: Int,
        failedCount: Int,
        unsupportedSkippedCount: Int
    ): Boolean =
        previousOwnedCount > 0 && (failedCount > 0 || unsupportedSkippedCount > 0)
}
