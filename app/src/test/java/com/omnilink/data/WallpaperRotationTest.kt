package com.omnilink.data

import org.junit.Assert.assertEquals
import org.junit.Test

class WallpaperRotationTest {
    @Test fun sequentialRotationWrapsAtEnd() {
        assertEquals(0, WallpaperRotation.nextIndex(2, 3, WallpaperRotationMode.SEQUENTIAL))
        assertEquals(2, WallpaperRotation.nextIndex(1, 3, WallpaperRotationMode.SEQUENTIAL))
    }

    @Test fun randomRotationNeverKeepsCurrentItemWhenMultipleItemsExist() {
        for (current in 0..3) {
            val next = WallpaperRotation.nextIndex(current, 4, WallpaperRotationMode.RANDOM, randomOffset = 1)
            assertEquals((current + 1) % 4, next)
        }
    }

    @Test fun randomOffsetIsBoundedAndSingleItemIsStable() {
        assertEquals(2, WallpaperRotation.nextIndex(1, 4, WallpaperRotationMode.RANDOM, randomOffset = 99))
        assertEquals(0, WallpaperRotation.nextIndex(8, 1, WallpaperRotationMode.RANDOM, randomOffset = 99))
        assertEquals(0, WallpaperRotation.nextIndex(-3, 0, WallpaperRotationMode.SEQUENTIAL))
    }
}
