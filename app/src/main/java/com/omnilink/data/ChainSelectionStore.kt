package com.omnilink.data

import android.content.Context
import org.json.JSONArray

/** Stores candidate node IDs only; credentials remain in encrypted NodeStore. */
class ChainSelectionStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("omnilink_chain_selection", Context.MODE_PRIVATE)

    data class Saved(
        val hops: List<List<String>>,
        val enabled: Boolean,
        val testUrl: String = DEFAULT_TEST_URL,
        val interval: String = DEFAULT_INTERVAL,
        val tolerance: Int = DEFAULT_TOLERANCE
    ) {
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

        val normalized = ChainSelectionNormalizer.normalize(loaded, validNodeIds)
        val testUrl = prefs.getString(KEY_TEST_URL, DEFAULT_TEST_URL).orEmpty()
            .trim().takeIf(::isSafeTestUrl) ?: DEFAULT_TEST_URL
        val interval = prefs.getString(KEY_INTERVAL, DEFAULT_INTERVAL).orEmpty()
            .takeIf { it in SUPPORTED_INTERVALS } ?: DEFAULT_INTERVAL
        val tolerance = prefs.getInt(KEY_TOLERANCE, DEFAULT_TOLERANCE).coerceIn(0, 1000)
        val saved = Saved(normalized, prefs.getBoolean(KEY_ENABLED, false), testUrl, interval, tolerance)
        if (saved.hops != loaded || testUrl != prefs.getString(KEY_TEST_URL, DEFAULT_TEST_URL) ||
            interval != prefs.getString(KEY_INTERVAL, DEFAULT_INTERVAL) ||
            tolerance != prefs.getInt(KEY_TOLERANCE, DEFAULT_TOLERANCE)) {
            save(saved.hops, saved.enabled, saved.testUrl, saved.interval, saved.tolerance)
        }
        return saved
    }

    fun save(
        hops: List<List<String>>,
        enabled: Boolean,
        testUrl: String = DEFAULT_TEST_URL,
        interval: String = DEFAULT_INTERVAL,
        tolerance: Int = DEFAULT_TOLERANCE
    ) {
        val normalized = ChainSelectionNormalizer.normalize(hops)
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
            .putString(KEY_TEST_URL, testUrl.trim().takeIf(::isSafeTestUrl) ?: DEFAULT_TEST_URL)
            .putString(KEY_INTERVAL, interval.takeIf { it in SUPPORTED_INTERVALS } ?: DEFAULT_INTERVAL)
            .putInt(KEY_TOLERANCE, tolerance.coerceIn(0, 1000))
            .apply()
    }

    fun save(first: List<String>, second: List<String>, enabled: Boolean) {
        val current = load()
        save(listOf(first, second), enabled, current.testUrl, current.interval, current.tolerance)
    }

    private fun isSafeTestUrl(value: String): Boolean {
        val uri = runCatching { java.net.URI(value) }.getOrNull() ?: return false
        return uri.scheme.equals("https", ignoreCase = true) && !uri.host.isNullOrBlank() &&
            uri.rawUserInfo == null && uri.rawFragment == null
    }

    private fun legacyHops(): List<List<String>> = listOf(
        prefs.getString(KEY_FIRST, "").orEmpty().split('|').filter(String::isNotBlank),
        prefs.getString(KEY_SECOND, "").orEmpty().split('|').filter(String::isNotBlank)
    )

    companion object {
        private const val KEY_HOPS = "candidate_hops_v2"
        private const val KEY_FIRST = "first_hop_ids"
        private const val KEY_SECOND = "second_hop_ids"
        private const val KEY_ENABLED = "chain_enabled"
        private const val KEY_TEST_URL = "chain_test_url"
        private const val KEY_INTERVAL = "chain_test_interval"
        private const val KEY_TOLERANCE = "chain_test_tolerance"
        const val DEFAULT_TEST_URL = "https://www.gstatic.com/generate_204"
        const val DEFAULT_INTERVAL = "3m"
        const val DEFAULT_TOLERANCE = 50
        private val SUPPORTED_INTERVALS = setOf("30s", "1m", "3m", "5m", "10m")
        const val MAX_HOPS = 5
        const val MAX_CANDIDATES_PER_HOP = 20
    }
}
