package com.omnilink.core.singbox

import com.omnilink.data.Node
import com.omnilink.data.NodeProtocol
import org.junit.Assert.assertTrue
import org.junit.Assert.assertFalse
import org.junit.Test

class SingBoxConfigBuilderTest {
    private fun node(
        protocol: NodeProtocol,
        raw: Map<String, String> = emptyMap(),
        tls: Boolean = false,
        network: String? = null,
        password: String? = "secret",
        uuid: String? = "123e4567-e89b-12d3-a456-426614174000",
        cipher: String? = "aes-128-gcm"
    ) = Node(
        id = "test", name = "test", protocol = protocol,
        server = "edge.example.com", port = 443,
        password = password, uuid = uuid, cipher = cipher,
        tls = tls, sni = "cdn.example.com", network = network,
        rawConfig = raw
    )

    @Test fun buildsVlessRealityWebsocketProfile() {
        val result = SingBoxConfigBuilder.build(
            node(
                NodeProtocol.VLESS,
                raw = mapOf("security" to "reality", "pbk" to "PUBLIC_KEY", "sid" to "abcd", "path" to "/ws", "host" to "cdn.example.com"),
                tls = true,
                network = "ws",
                password = null
            )
        )
        assertTrue(result is SingBoxBuildResult.Success)
        val json = (result as SingBoxBuildResult.Success).json
        assertTrue(json.contains("\"type\":\"vless\""))
        assertTrue(json.contains("\"public_key\":\"PUBLIC_KEY\""))
        assertTrue(json.contains("\"short_id\":\"abcd\""))
        assertTrue(json.contains("\"type\":\"ws\""))
        assertTrue(json.contains("\"final\":\"proxy\""))
        assertTrue(json.contains("\"tag\":\"dns-direct\""))
        assertTrue(json.contains("\"tag\":\"dns-remote\""))
        assertTrue(json.contains("\"default_domain_resolver\":\"dns-direct\""))
        assertTrue(json.contains("\"action\":\"hijack-dns\""))
    }

    @Test fun buildsShadowsocksProfile() {
        val result = SingBoxConfigBuilder.build(node(NodeProtocol.SHADOWSOCKS))
        assertTrue(result is SingBoxBuildResult.Success)
        val json = (result as SingBoxBuildResult.Success).json
        assertTrue(json.contains("\"type\":\"shadowsocks\""))
        assertTrue(json.contains("\"method\":\"aes-128-gcm\""))
        assertTrue(json.contains("\"password\":\"secret\""))
    }

    @Test fun rejectsShadowsocksPluginsInsteadOfSilentlyDroppingThem() {
        val result = SingBoxConfigBuilder.build(
            node(NodeProtocol.SHADOWSOCKS, raw = mapOf("plugin" to "obfs-local"))
        )
        assertTrue(result is SingBoxBuildResult.Unsupported)
        assertTrue((result as SingBoxBuildResult.Unsupported).reason.contains("插件"))
    }

    @Test fun rejectsRealityWithoutPublicKey() {
        val result = SingBoxConfigBuilder.build(
            node(NodeProtocol.VLESS, raw = mapOf("security" to "reality"), tls = true, password = null)
        )
        assertTrue(result is SingBoxBuildResult.Unsupported)
        assertTrue((result as SingBoxBuildResult.Unsupported).reason.contains("Reality"))
    }

    @Test fun preservesExplicitCertificateVerificationOverride() {
        val result = SingBoxConfigBuilder.build(
            node(NodeProtocol.VLESS, raw = mapOf("insecure" to "true"), tls = true, password = null)
        )
        assertTrue(result is SingBoxBuildResult.Success)
        assertTrue((result as SingBoxBuildResult.Success).json.contains("\"insecure\":true"))
    }

    @Test fun rejectsUnconvertedDialerProxyAndMultiplexFeatures() {
        listOf(
            mapOf("dialer-proxy" to "upstream"),
            mapOf("smux" to "enabled"),
            mapOf("multiplex" to "true")
        ).forEach { raw ->
            val result = SingBoxConfigBuilder.build(node(NodeProtocol.VLESS, raw = raw, password = null))
            assertTrue(result is SingBoxBuildResult.Unsupported)
        }
    }

    @Test fun rejectsWireguardUntilPeerFieldsExist() {
        val result = SingBoxConfigBuilder.build(node(NodeProtocol.WIREGUARD))
        assertTrue(result is SingBoxBuildResult.Unsupported)
        assertTrue((result as SingBoxBuildResult.Unsupported).reason.contains("WireGuard"))
    }

    @Test fun rejectsUnknownTransportRatherThanDroppingIt() {
        val result = SingBoxConfigBuilder.build(node(NodeProtocol.VLESS, network = "xhttp", password = null))
        assertTrue(result is SingBoxBuildResult.Unsupported)
        assertTrue((result as SingBoxBuildResult.Unsupported).reason.contains("xhttp"))
    }
    @Test fun buildsHysteriaWithRequiredBandwidthAndAuthString() {
        val result = SingBoxConfigBuilder.build(
            node(
                NodeProtocol.HYSTERIA,
                raw = mapOf("auth-str" to "auth-secret", "up" to "100 Mbps", "down" to "1 Gbps", "obfs" to "obfs-secret"),
                tls = true,
                password = null
            )
        )
        assertTrue(result is SingBoxBuildResult.Success)
        val json = (result as SingBoxBuildResult.Success).json
        assertTrue(json.contains("\"auth_str\":\"auth-secret\""))
        assertTrue(json.contains("\"up_mbps\":100.0"))
        assertTrue(json.contains("\"down_mbps\":1000.0"))
        assertTrue(json.contains("\"obfs\":\"obfs-secret\""))
    }

    @Test fun rejectsHysteriaWithoutRequiredBandwidth() {
        val result = SingBoxConfigBuilder.build(
            node(NodeProtocol.HYSTERIA, raw = mapOf("auth-str" to "secret"), tls = true, password = null)
        )
        assertTrue(result is SingBoxBuildResult.Unsupported)
    }

    @Test fun mapsTlsInsecureAndAlpnOptions() {
        val result = SingBoxConfigBuilder.build(
            node(NodeProtocol.VLESS, raw = mapOf("skip-cert-verify" to "true", "alpn" to "h2,http/1.1"), tls = true, password = null)
        )
        assertTrue(result is SingBoxBuildResult.Success)
        val json = (result as SingBoxBuildResult.Success).json
        assertTrue(json.contains("\"insecure\":true"))
        assertTrue(json.contains("\"alpn\":[\"h2\",\"http/1.1\"]"))
    }

}
