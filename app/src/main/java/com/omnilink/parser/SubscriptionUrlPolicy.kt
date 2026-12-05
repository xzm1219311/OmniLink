package com.omnilink.parser

import java.net.URI
import java.net.URL

/** Strict URL policy for credential-bearing subscription requests and redirects. */
internal object SubscriptionUrlPolicy {
    /**
     * Distinguishes a remote subscription endpoint from a single HTTP(S) proxy URI.
     * Subscription endpoints normally carry a path or query; proxy URIs normally
     * identify the proxy authority and optional credentials/fragment.
     */
    fun isRemoteSubscriptionAddress(address: String): Boolean {
        val uri = runCatching { URI(address.trim()) }.getOrNull() ?: return false
        if (!uri.scheme.equals("https", ignoreCase = true) &&
            !uri.scheme.equals("http", ignoreCase = true)
        ) return false
        if (uri.host.isNullOrBlank()) return false
        return (!uri.rawPath.isNullOrBlank() && uri.rawPath != "/") || uri.rawQuery != null
    }

    fun parse(address: String): URL {
        val uri = runCatching { URI(address.trim()) }.getOrNull()
            ?: throw IllegalArgumentException("订阅地址格式无效")
        require(uri.scheme.equals("https", ignoreCase = true)) {
            "为保护订阅凭据，目前只允许 HTTPS 订阅地址"
        }
        require(!uri.host.isNullOrBlank()) { "订阅地址缺少有效主机名" }
        require(uri.rawUserInfo == null) { "订阅地址不能包含内嵌用户名或密码" }
        require(uri.rawFragment == null) { "订阅地址不能包含 URL 片段" }
        require(uri.port in -1..65535) { "订阅地址端口无效" }
        return uri.toURL()
    }

    fun resolveRedirect(current: URL, location: String): URL {
        require(location.isNotBlank()) { "订阅重定向缺少 Location" }
        val next = URL(current, location)
        return parse(next.toExternalForm())
    }
}
