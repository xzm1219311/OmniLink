package com.omnilink.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.URL
import java.net.InetAddress
import java.net.Inet6Address
import javax.net.ssl.HttpsURLConnection

/** Fetches the public IP through the app's current Android network route (and therefore the active VPN when connected). */
object NetworkDiagnostics {
    suspend fun fetchPublicIp(): Result<String> = withContext(Dispatchers.IO) {
        val endpoints = listOf("https://api.ipify.org", "https://api64.ipify.org", "https://ipv4.icanhazip.com", "https://checkip.amazonaws.com")
        var lastError: Exception? = null
        for (endpoint in endpoints) {
            var connection: HttpsURLConnection? = null
            try {
                connection = (URL(endpoint).openConnection() as HttpsURLConnection).apply {
                    connectTimeout = 5_000
                    readTimeout = 5_000
                    requestMethod = "GET"
                    setRequestProperty("Accept", "text/plain")
                    setRequestProperty("Cache-Control", "no-cache")
                }
                val status = connection.responseCode
                check(status == HttpsURLConnection.HTTP_OK) { "出口检测服务返回 HTTP $status" }
                val value = connection.inputStream.bufferedReader().use { it.readText().trim() }
                check(isIpLiteral(value)) { "出口检测服务返回了无效 IP" }
                return@withContext Result.success(value)
            } catch (error: Exception) {
                lastError = error
            } finally {
                connection?.disconnect()
            }
        }
        Result.failure(lastError ?: IllegalStateException("出口 IP 检测失败"))
    }

    internal fun isIpLiteral(value: String): Boolean {
        if (value.matches(Regex("""\d{1,3}(\.\d{1,3}){3}"""))) {
            return value.split('.').all { part -> part.toIntOrNull()?.let { it in 0..255 } == true }
        }
        if (!value.contains(':') || !value.matches(Regex("""[0-9a-fA-F:]+"""))) return false
        return runCatching { InetAddress.getByName(value) is Inet6Address }.getOrDefault(false)
    }
}
