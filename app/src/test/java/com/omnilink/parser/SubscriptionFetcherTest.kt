package com.omnilink.parser

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SubscriptionFetcherTest {
    @Test fun rejectsPlainHttpToProtectSubscriptionTokens() {
        val result = SubscriptionFetcher.fetch("http://example.com/sub?token=secret")
        assertTrue(result.isFailure)
        assertTrue(result.exceptionOrNull()?.message.orEmpty().contains("HTTPS"))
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
}
