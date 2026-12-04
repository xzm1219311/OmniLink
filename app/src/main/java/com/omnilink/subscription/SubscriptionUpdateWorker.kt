package com.omnilink.subscription

import android.content.Context
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import com.omnilink.data.SubscriptionStore

class SubscriptionUpdateWorker(
    context: Context,
    params: WorkerParameters
) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = try {
        val store = SubscriptionStore(applicationContext)
        val now = System.currentTimeMillis()
        val dueProfiles = store.load().filter { profile ->
            profile.autoUpdate &&
                (profile.lastUpdatedAt == 0L ||
                    now - profile.lastUpdatedAt >= profile.intervalMinutes.coerceIn(15, 1440) * 60_000L)
        }
        dueProfiles.forEach { profile ->
            when (val result = SubscriptionUpdater.refresh(applicationContext, profile)) {
                is SubscriptionRefreshResult.Success -> Unit
                is SubscriptionRefreshResult.Failure ->
                    SubscriptionUpdater.markFailure(applicationContext, profile, result.reason)
            }
        }
        Result.success()
    } catch (_: Exception) {
        Result.retry()
    }
}
