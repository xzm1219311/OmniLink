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
        if (uri.scheme?.equals("https", ignoreCase = true) != true &&
            uri.scheme?.equals("http", ignoreCase = true) != true
        ) return false
        if (uri.host.isNullOrBlank()) return false
        return (!uri.rawPath.isNullOrBlank() && uri.rawPath != "/") || uri.rawQuery != null
    }

    fun isHttpRemoteSubscriptionAddress(address: String): Boolean {
        val uri = runCatching { URI(address.trim()) }.getOrNull() ?: return false
        return uri.scheme?.equals("http", ignoreCase = true) == true &&
            !uri.host.isNullOrBlank() &&
            ((!uri.rawPath.isNullOrBlank() && uri.rawPath != "/") || uri.rawQuery != null)
    }

    fun parse(address: String, allowInsecureHttp: Boolean = false): URL {
        val uri = runCatching { URI(address.trim()) }.getOrNull()
            ?: throw IllegalArgumentException("订阅地址格式无效")
        val isHttps = uri.scheme?.equals("https", ignoreCase = true) == true
        val isHttp = uri.scheme?.equals("http", ignoreCase = true) == true
        require(isHttps || (isHttp && allowInsecureHttp)) {
            if (isHttp) "HTTP 订阅尚未获得本次明文传输确认" else "订阅地址仅支持 HTTP 或 HTTPS"
        }
        require(!uri.host.isNullOrBlank()) { "订阅地址缺少有效主机名" }
        require(uri.rawUserInfo == null) { "订阅地址不能包含内嵌用户名或密码" }
        require(uri.rawFragment == null) { "订阅地址不能包含 URL 片段" }
        require(uri.port in -1..65535) { "订阅地址端口无效" }
        return uri.toURL()
    }

    fun resolveRedirect(current: URL, location: String, allowInsecureHttp: Boolean = false): URL {
        require(location.isNotBlank()) { "订阅重定向缺少 Location" }
        val next = URL(current, location)
        val parsed = parse(next.toExternalForm(), allowInsecureHttp)
        require(current.host.equals(parsed.host, ignoreCase = true)) {
            "订阅重定向更换了服务器主机名，已阻止以防订阅凭据泄露"
        }
        require(!(current.protocol.equals("https", ignoreCase = true) &&
            parsed.protocol.equals("http", ignoreCase = true))) {
            "已阻止订阅重定向从 HTTPS 降级到 HTTP"
        }
        val currentPort = if (current.port >= 0) current.port else if (current.protocol == "https") 443 else 80
        val nextPort = if (parsed.port >= 0) parsed.port else if (parsed.protocol == "https") 443 else 80
        val isHttpsUpgrade = current.protocol.equals("http", true) &&
            parsed.protocol.equals("https", true) && currentPort == 80 && nextPort == 443
        require(currentPort == nextPort || isHttpsUpgrade) {
            "订阅重定向更换了服务器端口，已阻止"
        }
        return parsed
    }
}
