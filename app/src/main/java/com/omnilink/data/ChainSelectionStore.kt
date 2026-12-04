package com.omnilink.data

import android.content.Context
import org.json.JSONArray

/** Stores candidate node IDs only; credentials remain in encrypted NodeStore. */
class ChainSelectionStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("omnilink_chain_selection", Context.MODE_PRIVATE)

    data class Saved(val hops: List<List<String>>, val enabled: Boolean) {
        val first: List<String> get() = hops.getOrElse(0) { emptyList() }
        val second: List<String> get() = hops.getOrElse(1) { emptyList() }
    }

    fun load(validNodeIds: Set<String>? = null): Saved {
        val encoded = prefs.getString(KEY_HOPS, null)
        val loaded = if (!encoded.isNullOrBlank()) {
            runCatching {
                val array = JSONArray(encoded)
                buildList {
                    for (i in 0 until array.length()) {
                        val hop = array.optJSONArray(i) ?: JSONArray()
                        add(buildList {
                            for (j in 0 until hop.length()) {
                                hop.optString(j).takeIf(String::isNotBlank)?.let(::add)
                            }
                        })
                    }
                }
            }.getOrElse { legacyHops() }
        } else legacyHops()

        val normalized = loaded.take(MAX_HOPS).ifEmpty { listOf(emptyList(), emptyList()) }
        val seen = mutableSetOf<String>()
        val filtered = normalized.map { candidates ->
            candidates.filter { id ->
                (validNodeIds == null || id in validNodeIds) && seen.add(id)
            }.take(MAX_CANDIDATES_PER_HOP)
        }.toMutableList()
        while (filtered.size < 2) filtered += emptyList()
        val saved = Saved(filtered, prefs.getBoolean(KEY_ENABLED, false))
        if (saved.hops != loaded) save(saved.hops, saved.enabled)
        return saved
    }

    fun save(hops: List<List<String>>, enabled: Boolean) {
        val normalized = hops.take(MAX_HOPS).map { it.distinct().take(MAX_CANDIDATES_PER_HOP) }
        val array = JSONArray()
        normalized.forEach { candidates ->
            val hop = JSONArray()
            candidates.forEach(hop::put)
            array.put(hop)
        }
        prefs.edit()
            .putString(KEY_HOPS, array.toString())
            .putString(KEY_FIRST, normalized.getOrElse(0) { emptyList() }.joinToString("|"))
            .putString(KEY_SECOND, normalized.getOrElse(1) { emptyList() }.joinToString("|"))
            .putBoolean(KEY_ENABLED, enabled)
            .apply()
    }

    fun save(first: List<String>, second: List<String>, enabled: Boolean) = save(listOf(first, second), enabled)

    private fun legacyHops(): List<List<String>> = listOf(
        prefs.getString(KEY_FIRST, "").orEmpty().split('|').filter(String::isNotBlank),
        prefs.getString(KEY_SECOND, "").orEmpty().split('|').filter(String::isNotBlank)
    )

    companion object {
        private const val KEY_HOPS = "candidate_hops_v2"
        private const val KEY_FIRST = "first_hop_ids"
        private const val KEY_SECOND = "second_hop_ids"
        private const val KEY_ENABLED = "chain_enabled"
        const val MAX_HOPS = 5
        const val MAX_CANDIDATES_PER_HOP = 20
    }
}
