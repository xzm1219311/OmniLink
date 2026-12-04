package com.omnilink.data

import org.junit.Assert.assertEquals
import org.junit.Test

class ChainSelectionNormalizerTest {
    @Test fun keepsTwoEmptyHopsAsMinimum() {
        assertEquals(listOf(emptyList<String>(), emptyList()), ChainSelectionNormalizer.normalize(emptyList()))
        assertEquals(listOf(listOf("a"), emptyList()), ChainSelectionNormalizer.normalize(listOf(listOf("a"))))
    }

    @Test fun removesUnknownBlankAndDuplicateNodeIdsAcrossHops() {
        val normalized = ChainSelectionNormalizer.normalize(
            listOf(listOf("a", "", "b", "a"), listOf("b", "c", "missing")),
            validNodeIds = setOf("a", "b", "c")
        )
        assertEquals(listOf(listOf("a", "b"), listOf("c")), normalized)
    }

    @Test fun limitsHopCountAndCandidatesPerHop() {
        val candidates = (1..25).map { "node-$it" }
        val hops = (1..7).map { hop -> (1..25).map { "hop-$hop-node-$it" } }
        val normalized = ChainSelectionNormalizer.normalize(hops)
        assertEquals(5, normalized.size)
        assertEquals(20, normalized.first().size)
        assertEquals(20, normalized[1].size)
    }
}
