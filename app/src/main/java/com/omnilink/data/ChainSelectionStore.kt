package com.omnilink.data

import android.content.Context

/** Stores node IDs and chain mode only; credentials remain in encrypted NodeStore. */
class ChainSelectionStore(context: Context) {
    private val prefs = context.getSharedPreferences("omnilink_chain_selection", Context.MODE_PRIVATE)
    data class Saved(val first: List<String>, val second: List<String>, val enabled: Boolean)

    fun load(validNodeIds: Set<String>? = null): Saved {
        val first = prefs.getString(KEY_FIRST, "").orEmpty().split('|').filter(String::isNotBlank)
        val second = prefs.getString(KEY_SECOND, "").orEmpty().split('|').filter(String::isNotBlank)
        val enabled = prefs.getBoolean(KEY_ENABLED, false)
        if (validNodeIds == null) return Saved(first, second, enabled)

        val validFirst = first.filter { it in validNodeIds }
        val validSecond = second.filter { it in validNodeIds && it !in validFirst }
        if (validFirst != first || validSecond != second) {
            save(validFirst, validSecond, enabled)
        }
        return Saved(validFirst, validSecond, enabled)
    }

    fun save(first: List<String>, second: List<String>, enabled: Boolean) {
        prefs.edit()
            .putString(KEY_FIRST, first.distinct().joinToString("|"))
            .putString(KEY_SECOND, second.distinct().joinToString("|"))
            .putBoolean(KEY_ENABLED, enabled)
            .apply()
    }

    companion object {
        private const val KEY_FIRST = "first_hop_ids"
        private const val KEY_SECOND = "second_hop_ids"
        private const val KEY_ENABLED = "chain_enabled"
    }
}
