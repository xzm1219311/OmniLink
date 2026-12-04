package com.omnilink.data

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/** Small local store for imported/manual nodes. Credentials stay in app-private preferences. */
class NodeStore(context: Context) {
    private val prefs = context.getSharedPreferences("omnilink_nodes", Context.MODE_PRIVATE)

    fun load(): List<Node> = runCatching {
        val array = JSONArray(prefs.getString(KEY_NODES, "[]"))
        buildList {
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
    }.getOrDefault(emptyList())

    fun save(nodes: List<Node>) {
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
        prefs.edit().putString(KEY_NODES, array.toString()).apply()
    }

    companion object { private const val KEY_NODES = "nodes_v1" }
}
