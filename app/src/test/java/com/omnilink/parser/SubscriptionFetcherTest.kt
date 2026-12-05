package com.omnilink.parser

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import java.net.URL
import org.junit.Test

class SubscriptionFetcherTest {
    @Test fun rejectsPlainHttpToProtectSubscriptionTokens() {
        val result = SubscriptionFetcher.fetch("http://example.com/sub?token=secret")
        assertTrue(result.isFailure)
        assertTrue(result.exceptionOrNull()?.message.orEmpty().contains("明文传输确认"))
    }

    @Test fun requiresExplicitOptInForHttpAndAllowsHttpsByDefault() {
        assertTrue(runCatching { SubscriptionUrlPolicy.parse("http://example.com/sub?token=x") }.isFailure)
        assertTrue(SubscriptionUrlPolicy.parse("http://example.com/sub?token=x", allowInsecureHttp = true).protocol == "http")
        assertTrue(SubscriptionUrlPolicy.parse("https://example.com/sub?token=x").protocol == "https")
    }

    @Test fun allowsSameHostHttpRedirectAndHttpsUpgradeButBlocksHostChangeAndDowngrade() {
        val http = URL("http://example.com/sub?token=x")
        assertTrue(SubscriptionUrlPolicy.resolveRedirect(http, "/next", true).protocol == "http")
        assertTrue(SubscriptionUrlPolicy.resolveRedirect(http, "https://example.com/secure", true).protocol == "https")
        assertTrue(runCatching { SubscriptionUrlPolicy.resolveRedirect(http, "http://other.example/sub", true) }.isFailure)
        assertTrue(runCatching { SubscriptionUrlPolicy.resolveRedirect(http, "http://example.com:8081/sub", true) }.isFailure)
        val https = URL("https://example.com/sub")
        assertTrue(runCatching { SubscriptionUrlPolicy.resolveRedirect(https, "http://example.com/plain", true) }.isFailure)
    }

    @Test fun detectsRemoteHttpAndHttpsSubscriptionAddressesButNotProxyUris() {
        assertTrue(SubscriptionUrlPolicy.isRemoteSubscriptionAddress("http://example.com/api/sub?token=secret"))
        assertTrue(SubscriptionUrlPolicy.isRemoteSubscriptionAddress("https://example.com/sub"))
        assertFalse(SubscriptionUrlPolicy.isRemoteSubscriptionAddress("http://user:pass@example.com:8080#proxy"))
        assertFalse(SubscriptionUrlPolicy.isRemoteSubscriptionAddress("not-a-url"))
    }

    @Test fun rejectsMalformedSubscriptionAddress() {
        val result = SubscriptionFetcher.fetch("not-a-url")
        assertTrue(result.isFailure)
    }

    @Test fun doesNotTreatRemoteAddressAsSubscriptionBody() {
        val result = SubscriptionParser.parse("https://example.com/sub?token=secret")
        assertFalse(result.parsedCount > 0)
        assertTrue(result.failedCount > 0)
    }
    @Test fun rejectsEmbeddedCredentialsFragmentsAndInvalidPorts() {
        listOf(
            "https://user:pass@example.com/sub",
            "https://example.com/sub#token",
            "https://example.com:70000/sub"
        ).forEach { address ->
            assertTrue(SubscriptionUrlPolicy.run { runCatching { parse(address) }.isFailure })
        }
    }

    @Test fun allowsQueryTokensAndRelativeHttpsRedirects() {
        val source = SubscriptionUrlPolicy.parse("https://example.com/sub?token=abc123")
        val redirected = SubscriptionUrlPolicy.resolveRedirect(source, "/new/path?token=abc123")
        assertTrue(redirected.toExternalForm().startsWith("https://example.com/new/path"))
    }

    @Test fun blocksUnsafeRedirectTargets() {
        val source = URL("https://example.com/sub")
        listOf(
            "http://example.net/steal",
            "//example.net:70000/sub",
            "https://user:pass@example.net/sub",
            "https://example.net/sub#fragment"
        ).forEach { location ->
            assertTrue(SubscriptionUrlPolicy.run { runCatching { resolveRedirect(source, location) }.isFailure })
        }
    }

}
