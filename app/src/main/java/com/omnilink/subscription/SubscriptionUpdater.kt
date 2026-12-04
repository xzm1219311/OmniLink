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
            val existing = nodeStore.load()
            val retained = existing.filterNot { it.rawConfig[SOURCE_KEY] == profile.id }
            val occupiedIds = retained.mapTo(mutableSetOf()) { it.id }
            val imported = parsed.nodes
                .distinctBy { it.id }
                .filterNot { it.id in occupiedIds }
                .map { node -> node.copy(rawConfig = node.rawConfig + (SOURCE_KEY to profile.id)) }

            if (imported.isEmpty()) {
                return@withContext SubscriptionRefreshResult.Failure(
                    "订阅节点均已存在于其他来源；未改动现有节点"
                )
            }

            nodeStore.save(retained + imported)
            val updated = profile.copy(
                lastUpdatedAt = System.currentTimeMillis(),
                lastStatus = "更新成功：${imported.size} 个节点；跳过 ${parsed.skippedCount}；错误 ${parsed.failedCount}",
                lastNodeCount = imported.size
            )
            SubscriptionStore(context).update(updated)
            SubscriptionRefreshResult.Success(updated, imported.size, parsed.skippedCount, parsed.failedCount)
        }

    fun markFailure(context: Context, profile: SubscriptionProfile, reason: String) {
        SubscriptionStore(context).update(profile.copy(lastStatus = "更新失败：$reason"))
    }
}
