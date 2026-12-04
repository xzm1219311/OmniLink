package com.omnilink.parser

import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.zip.GZIPInputStream
import java.nio.charset.Charset

/** Fetches remote subscription text before passing it to the offline format parser. */
object SubscriptionFetcher {
    private const val CONNECT_TIMEOUT_MS = 12_000
    private const val READ_TIMEOUT_MS = 18_000
    private const val MAX_RESPONSE_BYTES = 2 * 1024 * 1024
    private const val MAX_REDIRECTS = 5

    fun fetch(address: String): Result<String> = runCatching {
        var current = URL(address.trim())
        require(current.protocol.equals("https", ignoreCase = true)) {
            "为保护订阅凭据，目前只允许 HTTPS 订阅地址"
        }
        var redirects = 0
        while (true) {
            val connection = (current.openConnection() as? HttpURLConnection)
                ?: error("无法建立 HTTP 连接")
            try {
                connection.instanceFollowRedirects = false
                connection.connectTimeout = CONNECT_TIMEOUT_MS
                connection.readTimeout = READ_TIMEOUT_MS
                connection.requestMethod = "GET"
                connection.setRequestProperty("User-Agent", "NekoBox/1.4.2")
                connection.setRequestProperty("Accept", "application/yaml, application/json, text/plain, */*")
                connection.setRequestProperty("Accept-Encoding", "gzip, identity")
                connection.setRequestProperty("Cache-Control", "no-cache")
                val status = connection.responseCode
                if (status in 300..399) {
                    check(redirects++ < MAX_REDIRECTS) { "订阅重定向次数过多" }
                    val location = connection.getHeaderField("Location") ?: error("订阅重定向缺少 Location")
                    val next = URL(current, location)
                    require(next.protocol.equals("https", ignoreCase = true)) {
                        "订阅重定向到非 HTTPS 地址，已阻止以免泄露 token"
                    }
                    current = next
                    continue
                }
                check(status in 200..299) {
                    val detail = connection.errorStream?.use { readLimited(it).toString(Charsets.UTF_8) }
                        ?.take(240).orEmpty()
                    "订阅服务器返回 HTTP $status${if (detail.isBlank()) "" else "：$detail"}"
                }
                val responseStream = connection.inputStream
                val decodedStream = if (connection.contentEncoding.equals("gzip", ignoreCase = true)) GZIPInputStream(responseStream) else responseStream
                val bytes = decodedStream.use(::readLimited)
                check(bytes.isNotEmpty()) { "订阅服务器返回空内容" }
                val charset = connection.contentType
                    ?.substringAfter("charset=", "")
                    ?.substringBefore(';')
                    ?.trim()
                    ?.takeIf(String::isNotBlank)
                    ?.let { runCatching { Charset.forName(it) }.getOrNull() }
                    ?: Charsets.UTF_8
                return@runCatching String(bytes, charset).removePrefix("\uFEFF")
            } finally {
                connection.disconnect()
            }
        }
        @Suppress("UNREACHABLE_CODE")
        error("无法获取订阅")
    }

    private fun readLimited(input: java.io.InputStream): ByteArray {
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        var total = 0
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            total += count
            require(total <= MAX_RESPONSE_BYTES) { "订阅内容超过 2 MB，已停止读取" }
            output.write(buffer, 0, count)
        }
        return output.toByteArray()
    }
}
