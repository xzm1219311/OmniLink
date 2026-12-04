package com.omnilink.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.nio.charset.StandardCharsets
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

data class SubscriptionProfile(
    val id: String,
    val name: String,
    val url: String,
    val autoUpdate: Boolean = true,
    val intervalMinutes: Int = 60,
    val lastUpdatedAt: Long = 0L,
    val lastStatus: String = "尚未更新",
    val lastNodeCount: Int = 0
)

/** Subscription URLs can contain credentials; keep the profile list encrypted with an app-private Keystore key. */
class SubscriptionStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("omnilink_subscriptions", Context.MODE_PRIVATE)

    fun load(): List<SubscriptionProfile> {
        val encrypted = prefs.getString(KEY_PROFILES, null) ?: return emptyList()
        return try {
            decodeProfiles(decrypt(encrypted))
        } catch (error: Exception) {
            throw IllegalStateException("订阅数据解密或解析失败；为保护原订阅，已阻止自动清空或覆盖", error)
        }
    }

    fun save(profiles: List<SubscriptionProfile>) {
        prefs.getString(KEY_PROFILES, null)?.let { existing ->
            try {
                decodeProfiles(decrypt(existing))
            } catch (error: Exception) {
                throw IllegalStateException("现有订阅数据无法读取；为保护原数据，已阻止覆盖", error)
            }
        }
        val array = JSONArray()
        profiles.distinctBy { it.id }.forEach { profile ->
            array.put(JSONObject()
                .put("id", profile.id)
                .put("name", profile.name)
                .put("url", profile.url)
                .put("autoUpdate", profile.autoUpdate)
                .put("intervalMinutes", profile.intervalMinutes.coerceIn(15, 1440))
                .put("lastUpdatedAt", profile.lastUpdatedAt)
                .put("lastStatus", profile.lastStatus)
                .put("lastNodeCount", profile.lastNodeCount))
        }
        prefs.edit().putString(KEY_PROFILES, encrypt(array.toString())).apply()
    }

    fun update(profile: SubscriptionProfile) {
        val profiles = load()
        save(if (profiles.any { it.id == profile.id }) profiles.map { if (it.id == profile.id) profile else it } else profiles + profile)
    }

    private fun decodeProfiles(plain: String): List<SubscriptionProfile> {
        val array = JSONArray(plain)
        return buildList {
            for (index in 0 until array.length()) {
                val item = array.optJSONObject(index) ?: continue
                val id = item.optString("id").takeIf(String::isNotBlank) ?: continue
                val url = item.optString("url").takeIf(String::isNotBlank) ?: continue
                add(SubscriptionProfile(
                    id = id,
                    name = item.optString("name").ifBlank { "订阅" },
                    url = url,
                    autoUpdate = item.optBoolean("autoUpdate", true),
                    intervalMinutes = item.optInt("intervalMinutes", 60).coerceIn(15, 1440),
                    lastUpdatedAt = item.optLong("lastUpdatedAt", 0L),
                    lastStatus = item.optString("lastStatus", "尚未更新"),
                    lastNodeCount = item.optInt("lastNodeCount", 0).coerceAtLeast(0)
                ))
            }
        }
    }

    private fun encrypt(value: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val encrypted = cipher.doFinal(value.toByteArray(StandardCharsets.UTF_8))
        return Base64.encodeToString(cipher.iv + encrypted, Base64.NO_WRAP)
    }

    private fun decrypt(value: String): String {
        val payload = Base64.decode(value, Base64.NO_WRAP)
        require(payload.size > GCM_IV_BYTES) { "订阅数据密文长度无效" }
        val iv = payload.copyOfRange(0, GCM_IV_BYTES)
        val encrypted = payload.copyOfRange(GCM_IV_BYTES, payload.size)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(GCM_TAG_BITS, iv))
        return String(cipher.doFinal(encrypted), StandardCharsets.UTF_8)
    }

    private fun getOrCreateKey(): SecretKey {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        (keyStore.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true)
                .build()
        )
        return generator.generateKey()
    }

    companion object {
        private const val KEY_PROFILES = "profiles_v1_encrypted"
        private const val KEY_ALIAS = "omnilink.subscription-store.aes"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_IV_BYTES = 12
        private const val GCM_TAG_BITS = 128
    }
}
