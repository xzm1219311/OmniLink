package com.omnilink.data

/** Deterministic index selection shared by the wallpaper rotator and unit tests. */
object WallpaperRotation {
    fun nextIndex(
        currentIndex: Int,
        itemCount: Int,
        mode: WallpaperRotationMode,
        randomOffset: Int = 1
    ): Int {
        if (itemCount <= 1) return 0
        val current = currentIndex.coerceIn(0, itemCount - 1)
        return when (mode) {
            WallpaperRotationMode.SEQUENTIAL -> (current + 1) % itemCount
            WallpaperRotationMode.RANDOM -> (current + randomOffset.coerceIn(1, itemCount - 1)) % itemCount
        }
    }
}
