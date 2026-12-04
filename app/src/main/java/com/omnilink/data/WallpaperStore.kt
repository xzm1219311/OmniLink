package com.omnilink.data

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

data class WallpaperMedia(val uri: String, val isVideo: Boolean)

enum class WallpaperRotationMode { SEQUENTIAL, RANDOM }

data class WallpaperSettings(
    val items: List<WallpaperMedia> = emptyList(),
    val selectedIndex: Int = 0,
    val rotationEnabled: Boolean = false,
    val rotationIntervalSeconds: Int = 30,
    val rotationMode: WallpaperRotationMode = WallpaperRotationMode.SEQUENTIAL,
    val muted: Boolean = true
)

/** Persists media URI grants' references and wallpaper behavior; media bytes remain in Android's document provider. */
class WallpaperStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("omnilink_wallpaper", Context.MODE_PRIVATE)

    fun load(): WallpaperSettings {
        val items = runCatching {
            val array = JSONArray(prefs.getString(KEY_ITEMS, "[]").orEmpty())
            buildList {
                for (index in 0 until array.length()) {
                    val item = array.optJSONObject(index) ?: continue
                    val uri = item.optString("uri").takeIf(String::isNotBlank) ?: continue
                    add(WallpaperMedia(uri, item.optBoolean("video", false)))
                }
            }
        }.getOrDefault(emptyList())
        val selected = prefs.getInt(KEY_SELECTED, 0).coerceIn(0, (items.size - 1).coerceAtLeast(0))
        val mode = runCatching {
            WallpaperRotationMode.valueOf(prefs.getString(KEY_MODE, WallpaperRotationMode.SEQUENTIAL.name).orEmpty())
        }.getOrDefault(WallpaperRotationMode.SEQUENTIAL)
        return WallpaperSettings(
            items = items,
            selectedIndex = selected,
            rotationEnabled = prefs.getBoolean(KEY_ROTATION, false),
            rotationIntervalSeconds = prefs.getInt(KEY_INTERVAL, 30).coerceIn(10, 600),
            rotationMode = mode,
            muted = prefs.getBoolean(KEY_MUTED, true)
        )
    }

    fun save(settings: WallpaperSettings) {
        val array = JSONArray()
        settings.items.distinctBy { it.uri }.forEach { item ->
            array.put(JSONObject().put("uri", item.uri).put("video", item.isVideo))
        }
        prefs.edit()
            .putString(KEY_ITEMS, array.toString())
            .putInt(KEY_SELECTED, settings.selectedIndex.coerceIn(0, (settings.items.size - 1).coerceAtLeast(0)))
            .putBoolean(KEY_ROTATION, settings.rotationEnabled)
            .putInt(KEY_INTERVAL, settings.rotationIntervalSeconds.coerceIn(10, 600))
            .putString(KEY_MODE, settings.rotationMode.name)
            .putBoolean(KEY_MUTED, settings.muted)
            .apply()
    }

    companion object {
        private const val KEY_ITEMS = "media_items"
        private const val KEY_SELECTED = "selected_index"
        private const val KEY_ROTATION = "rotation_enabled"
        private const val KEY_INTERVAL = "rotation_interval_seconds"
        private const val KEY_MODE = "rotation_mode"
        private const val KEY_MUTED = "video_muted"
    }
}
