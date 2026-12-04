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

/** Persists node profiles in app-private preferences with an Android Keystore AES-GCM key. */
class NodeStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("omnilink_nodes", Context.MODE_PRIVATE)

    fun load(): List<Node> {
        try {
            migrateLegacyIfNeeded()
        } catch (error: Exception) {
            throw IllegalStateException("旧版节点数据迁移失败；原始数据已保留，未自动清空", error)
        }
        val encrypted = prefs.getString(KEY_NODES, null) ?: return emptyList()
        return try {
            decodeNodes(decrypt(encrypted))
        } catch (error: Exception) {
            throw IllegalStateException("节点数据解密或解析失败；为保护原数据，已阻止自动清空或覆盖", error)
        }
    }

    fun save(nodes: List<Node>) {
        try {
            migrateLegacyIfNeeded()
        } catch (error: Exception) {
            throw IllegalStateException("旧版节点数据无法安全迁移；为保护原数据，已阻止覆盖", error)
        }
        prefs.getString(KEY_NODES, null)?.let { existing ->
            try {
                decodeNodes(decrypt(existing))
            } catch (error: Exception) {
                throw IllegalStateException("现有节点数据无法读取；为保护原数据，已阻止覆盖", error)
            }
        }
        val array = JSONArray()
        nodes.forEach { node ->
            val raw = JSONObject()
            node.rawConfig.forEach { (key, value) -> raw.put(key, value) }
            val item = JSONObject()
                .put("id", node.id)
                .put("name", node.name)
                .put("protocol", node.protocol.name)
                .put("server", node.server)
                .put("port", node.port)
                .put("tls", node.tls)
                .put("rawConfig", raw)
                .put("status", node.status)
            node.username?.let { item.put("username", it) }
            node.password?.let { item.put("password", it) }
            node.cipher?.let { item.put("cipher", it) }
            node.uuid?.let { item.put("uuid", it) }
            node.alterId?.let { item.put("alterId", it) }
            node.network?.let { item.put("network", it) }
            node.sni?.let { item.put("sni", it) }
            node.fingerprint?.let { item.put("fingerprint", it) }
            node.flow?.let { item.put("flow", it) }
            node.udp?.let { item.put("udp", it) }
            node.rawUri?.let { item.put("rawUri", it) }
            array.put(item)
        }
        prefs.edit().putString(KEY_NODES, encrypt(array.toString())).apply()
    }

    /** Encrypts the previous plaintext nodes_v1 payload before any read/write can replace it. */
    private fun migrateLegacyIfNeeded() {
        if (prefs.getString(KEY_NODES, null) != null) return
        val legacy = prefs.getString(KEY_LEGACY_NODES, null) ?: return
        // Validate the old payload first. If it is malformed, leave it untouched for recovery.
        decodeNodes(legacy)
        val encrypted = encrypt(legacy)
        check(
            prefs.edit()
                .putString(KEY_NODES, encrypted)
                .remove(KEY_LEGACY_NODES)
                .commit()
        ) { "无法原子保存加密后的旧版节点数据" }
    }

    private fun decodeNodes(plain: String): List<Node> {
        val array = JSONArray(plain)
        return buildList {
            for (index in 0 until array.length()) {
                val item = array.getJSONObject(index)
                val raw = item.optJSONObject("rawConfig") ?: JSONObject()
                val rawMap = buildMap {
                    raw.keys().forEach { key -> put(key, raw.optString(key)) }
                }
                add(Node(
                    id = item.getString("id"),
                    name = item.getString("name"),
                    protocol = NodeProtocol.valueOf(item.getString("protocol")),
                    server = item.getString("server"),
                    port = item.getInt("port"),
                    username = item.optString("username").takeIf(String::isNotEmpty),
                    password = item.optString("password").takeIf(String::isNotEmpty),
                    cipher = item.optString("cipher").takeIf(String::isNotEmpty),
                    uuid = item.optString("uuid").takeIf(String::isNotEmpty),
                    alterId = if (item.has("alterId") && !item.isNull("alterId")) item.optInt("alterId") else null,
                    network = item.optString("network").takeIf(String::isNotEmpty),
                    tls = item.optBoolean("tls"),
                    sni = item.optString("sni").takeIf(String::isNotEmpty),
                    fingerprint = item.optString("fingerprint").takeIf(String::isNotEmpty),
                    flow = item.optString("flow").takeIf(String::isNotEmpty),
                    udp = if (item.has("udp") && !item.isNull("udp")) item.optBoolean("udp") else null,
                    rawUri = item.optString("rawUri").takeIf(String::isNotEmpty),
                    rawConfig = rawMap,
                    status = item.optString("status", "未测试")
                ))
            }
        }
    }

    private fun encrypt(value: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val ciphertext = cipher.doFinal(value.toByteArray(StandardCharsets.UTF_8))
        return Base64.encodeToString(cipher.iv + ciphertext, Base64.NO_WRAP)
    }

    private fun decrypt(value: String): String {
        val payload = Base64.decode(value, Base64.NO_WRAP)
        require(payload.size > GCM_IV_BYTES) { "节点数据密文长度无效" }
        val iv = payload.copyOfRange(0, GCM_IV_BYTES)
        val ciphertext = payload.copyOfRange(GCM_IV_BYTES, payload.size)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(GCM_TAG_BITS, iv))
        return String(cipher.doFinal(ciphertext), StandardCharsets.UTF_8)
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
        private const val KEY_NODES = "nodes_v2_encrypted"
        private const val KEY_LEGACY_NODES = "nodes_v1"
        private const val KEY_ALIAS = "omnilink.node-store.aes"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_IV_BYTES = 12
        private const val GCM_TAG_BITS = 128
    }
}
