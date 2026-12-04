package com.omnilink.data

/** Sanitizes persisted candidate pools while preserving hop order. */
object ChainSelectionNormalizer {
    const val MAX_HOPS = 5
    const val MAX_CANDIDATES_PER_HOP = 20

    fun normalize(hops: List<List<String>>, validNodeIds: Set<String>? = null): List<List<String>> {
        val source = hops.take(MAX_HOPS).ifEmpty { listOf(emptyList(), emptyList()) }
        val seen = mutableSetOf<String>()
        val result = source.map { candidates ->
            candidates.asSequence()
                .filter(String::isNotBlank)
                .filter { validNodeIds == null || it in validNodeIds }
                .filter { seen.add(it) }
                .take(MAX_CANDIDATES_PER_HOP)
                .toList()
        }.toMutableList()
        while (result.size < 2) result.add(emptyList())
        return result
    }
}
