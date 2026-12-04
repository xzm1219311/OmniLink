package com.omnilink.core

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NetworkDiagnosticsTest {
    @Test fun acceptsValidIpv4AndIpv6Literals() {
        assertTrue(NetworkDiagnostics.isIpLiteral("1.1.1.1"))
        assertTrue(NetworkDiagnostics.isIpLiteral("203.0.113.7"))
        assertTrue(NetworkDiagnostics.isIpLiteral("2606:4700:4700::1111"))
        assertTrue(NetworkDiagnostics.isIpLiteral("2001:4860:4860::8888"))
        assertTrue(NetworkDiagnostics.isIpLiteral("::1"))
    }

    @Test fun rejectsMalformedAndNonIpValues() {
        assertFalse(NetworkDiagnostics.isIpLiteral("999.1.1.1"))
        assertFalse(NetworkDiagnostics.isIpLiteral("1.1.1"))
        assertFalse(NetworkDiagnostics.isIpLiteral("::::"))
        assertFalse(NetworkDiagnostics.isIpLiteral("api.ipify.org"))
        assertFalse(NetworkDiagnostics.isIpLiteral("HTTP/1.1 200 OK"))
        assertFalse(NetworkDiagnostics.isIpLiteral(""))
    }
}
