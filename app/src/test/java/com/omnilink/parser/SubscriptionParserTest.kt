package com.omnilink.parser

import com.omnilink.data.NodeProtocol
import com.omnilink.core.singbox.SingBoxBuildResult
import com.omnilink.core.singbox.SingBoxConfigBuilder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

class SubscriptionParserTest {
    @Test fun parsesVlessRealityUriAndKeepsTransportFields() {
        val result = NodeUriParser.parse("vless://123e4567-e89b-12d3-a456-426614174000@example.com:443?encryption=none&security=reality&sni=cdn.example.com&type=ws&flow=xtls-rprx-vision#edge")
        assertTrue(result.isSuccess)
        val node = result.getOrThrow()
        assertEquals(NodeProtocol.VLESS, node.protocol)
        assertEquals("example.com", node.server)
        assertEquals(443, node.port)
        assertEquals("123e4567-e89b-12d3-a456-426614174000", node.uuid)
        assertTrue(node.tls)
        assertEquals("cdn.example.com", node.sni)
        assertEquals("ws", node.network)
        assertEquals("edge", node.name)
    }

    @Test fun parsesBase64ShadowsocksUri() {
        val credentials = Base64.getEncoder().encodeToString("aes-128-gcm:secret".toByteArray())
        val result = NodeUriParser.parse("ss://$credentials@example.com:8388#home")
        assertTrue(result.isSuccess)
        assertEquals(NodeProtocol.SHADOWSOCKS, result.getOrThrow().protocol)
        assertEquals("aes-128-gcm", result.getOrThrow().cipher)
        assertEquals("secret", result.getOrThrow().password)
    }

    @Test fun parsesVmessBase64Json() {
        val json = """{"v":"2","ps":"vmess-home","add":"vmess.example.com","port":"443","id":"123e4567-e89b-12d3-a456-426614174000","aid":"0","net":"ws","tls":"tls"}"""
        val encoded = Base64.getEncoder().withoutPadding().encodeToString(json.toByteArray())
        val node = NodeUriParser.parse("vmess://$encoded").getOrThrow()
        assertEquals(NodeProtocol.VMESS, node.protocol)
        assertEquals("vmess.example.com", node.server)
        assertEquals("ws", node.network)
        assertTrue(node.tls)
    }

    @Test fun parsesStringAlterIdAsIntegerFromClashYaml() {
        val yaml = """
            proxies:
              - name: vmess-string-aid
                type: vmess
                server: vmess.example.com
                port: 443
                uuid: 123e4567-e89b-12d3-a456-426614174000
                alterId: "16"
        """.trimIndent()
        val result = SubscriptionParser.parse(yaml)
        assertEquals(16, result.nodes.single().alterId)
        val built = SingBoxConfigBuilder.build(result.nodes.single())
        assertTrue(built is SingBoxBuildResult.Success)
        assertTrue((built as SingBoxBuildResult.Success).json.contains("\\"alter_id\\":16"))
    }

    @Test fun rejectsMalformedAlterIdInsteadOfSilentlyDroppingIt() {
        val yaml = """
            proxies:
              - name: vmess-bad-aid
                type: vmess
                server: vmess.example.com
                port: 443
                uuid: 123e4567-e89b-12d3-a456-426614174000
                alterId: "1.5"
        """.trimIndent()
        val result = SubscriptionParser.parse(yaml)
        assertEquals(0, result.parsedCount)
        assertTrue(result.errors.single().reason.contains("alterId"))
    }

    @Test fun sstpEntriesAreReportedAsUnsupportedInsteadOfSilentlyDropped() {
        val result = SubscriptionParser.parse(
            "sstp://vpn.example.com:443#VPN-Gate\nss://YWVzLTEyOC1nY206cGFzcw==@proxy.example.com:8388#working"
        )

        assertEquals(1, result.parsedCount)
        assertEquals(1, result.skippedCount)
        assertEquals(0, result.failedCount)
        assertEquals("sstp", result.skipped.single().protocol)
        assertTrue(result.skipped.single().reason.contains("sstp"))
        assertTrue(result.skipped.single().reason.contains("跳过"))
    }

    @Test fun clashImportReportsUnsupportedAndMalformedEntries() {
        val yaml = """
            proxies:
              - name: vless-a
                type: vless
                server: a.example.com
                port: 443
                uuid: 123e4567-e89b-12d3-a456-426614174000
                tls: true
              - name: old-ssr
                type: ssr
                server: b.example.com
                port: 443
              - name: broken
                type: trojan
                server: c.example.com
        """.trimIndent()
        val result = SubscriptionParser.parse(yaml)
        assertEquals(SubscriptionFormat.CLASH_YAML, result.format)
        assertEquals(1, result.parsedCount)
        assertEquals(1, result.skippedCount)
        assertEquals(1, result.failedCount)
        assertEquals(3, result.totalEntries)
        assertTrue(result.skipped.first().reason.contains("ssr"))
    }

    @Test fun clashProtocolTypeIsNotMistakenForTransport() {
        val yaml = """
            proxies:
              - name: ss-home
                type: ss
                server: ss.example.com
                port: 8388
                cipher: aes-128-gcm
                password: secret
        """.trimIndent()
        val node = SubscriptionParser.parse(yaml).nodes.single()
        assertEquals(NodeProtocol.SHADOWSOCKS, node.protocol)
        assertEquals(null, node.network)
        assertTrue(SingBoxConfigBuilder.build(node) is SingBoxBuildResult.Success)
    }

    @Test fun mapsNestedClashWebsocketAndRealityOptions() {
        val yaml = """
            proxies:
              - name: reality-ws
                type: vless
                server: edge.example.com
                port: 443
                uuid: 123e4567-e89b-12d3-a456-426614174000
                tls: true
                servername: cdn.example.com
                client-fingerprint: chrome
                ws-opts:
                  path: /connect
                  headers:
                    Host: ws.example.com
                reality-opts:
                  public-key: example-public-key
                  short-id: abcd
        """.trimIndent()
        val result = SubscriptionParser.parse(yaml)
        val node = result.nodes.single()
        assertEquals("ws", node.network)
        assertEquals("/connect", node.rawConfig["path"])
        assertEquals("ws.example.com", node.rawConfig["host"])
        assertEquals("example-public-key", node.rawConfig["pbk"])
        assertEquals("abcd", node.rawConfig["sid"])
        val built = SingBoxConfigBuilder.build(node)
        assertTrue(built is SingBoxBuildResult.Success)
        val json = (built as SingBoxBuildResult.Success).json
        assertTrue(json.contains("\"path\":\"/connect\""))
        assertTrue(json.contains("\"Host\":\"ws.example.com\""))
        assertTrue(json.contains("\"public_key\":\"example-public-key\""))
    }

    @Test fun parsesSingBoxJsonAndDoesNotTreatDirectAsNode() {
        val json = """{"outbounds":[{"type":"vless","tag":"main","server":"sb.example.com","server_port":443,"uuid":"123e4567-e89b-12d3-a456-426614174000","tls":{"enabled":true,"server_name":"cdn.example.com"}},{"type":"direct","tag":"direct"}]}"""
        val result = SubscriptionParser.parse(json)
        assertEquals(SubscriptionFormat.SING_BOX_JSON, result.format)
        assertEquals(1, result.parsedCount)
        assertEquals(1, result.skippedCount)
        assertEquals("cdn.example.com", result.nodes.single().sni)
    }

    @Test fun mapsNestedSingBoxRealityUtlsAndWebsocketTransport() {
        val json = """{"outbounds":[{"type":"vless","tag":"reality-ws","server":"edge.example.com","server_port":443,"uuid":"123e4567-e89b-12d3-a456-426614174000","flow":"xtls-rprx-vision","transport":{"type":"ws","path":"/connect","headers":{"Host":"ws.example.com"}},"tls":{"enabled":true,"server_name":"cdn.example.com","utls":{"enabled":true,"fingerprint":"chrome"},"reality":{"enabled":true,"public_key":"example-public-key","short_id":"abcd"}}}]}"""
        val result = SubscriptionParser.parse(json)
        val node = result.nodes.single()
        assertEquals("ws", node.network)
        assertEquals("chrome", node.fingerprint)
        assertEquals("/connect", node.rawConfig["path"])
        assertEquals("ws.example.com", node.rawConfig["host"])
        assertEquals("example-public-key", node.rawConfig["pbk"])
        assertEquals("abcd", node.rawConfig["sid"])
        val built = SingBoxConfigBuilder.build(node)
        assertTrue(built is SingBoxBuildResult.Success)
        val config = (built as SingBoxBuildResult.Success).json
        assertTrue(config.contains("\"fingerprint\":\"chrome\""))
        assertTrue(config.contains("\"public_key\":\"example-public-key\""))
        assertTrue(config.contains("\"path\":\"/connect\""))
    }

    @Test fun importsHysteria2ObfuscationFromClashAndSingBox() {
        val clash = """
            proxies:
              - name: hy2-clash
                type: hysteria2
                server: hy2.example.com
                port: 443
                password: secret
                obfs: salamander
                obfs-password: camouflage
        """.trimIndent()
        val clashNode = SubscriptionParser.parse(clash).nodes.single()
        val clashConfig = SingBoxConfigBuilder.build(clashNode)
        assertTrue(clashConfig is SingBoxBuildResult.Success)
        assertTrue((clashConfig as SingBoxBuildResult.Success).json.contains("\"type\":\"salamander\""))
        assertTrue(clashConfig.json.contains("\"password\":\"camouflage\""))

        val singBox = """{"outbounds":[{"type":"hysteria2","tag":"hy2-singbox","server":"hy2.example.com","server_port":443,"password":"secret","tls":{"enabled":true},"obfs":{"type":"salamander","password":"camouflage"}}]}"""
        val singBoxNode = SubscriptionParser.parse(singBox).nodes.single()
        val singBoxConfig = SingBoxConfigBuilder.build(singBoxNode)
        assertTrue(singBoxConfig is SingBoxBuildResult.Success)
        assertTrue((singBoxConfig as SingBoxBuildResult.Success).json.contains("\"type\":\"salamander\""))
        assertTrue(singBoxConfig.json.contains("\"password\":\"camouflage\""))
    }

    @Test fun retainsSingBoxTlsInsecureAndMultiplexMarkers() {
        val json = """{"outbounds":[{"type":"vless","tag":"multiplexed","server":"edge.example.com","server_port":443,"uuid":"123e4567-e89b-12d3-a456-426614174000","tls":{"enabled":true,"insecure":true},"multiplex":{"enabled":true,"protocol":"smux"}}]}"""
        val node = SubscriptionParser.parse(json).nodes.single()
        assertEquals("true", node.rawConfig["insecure"])
        assertEquals("true", node.rawConfig["multiplex"])
        assertTrue(SingBoxConfigBuilder.build(node) is SingBoxBuildResult.Unsupported)
    }

    @Test fun parsesSip008JsonArray() {
        val json = """[{"server":"ss.example.com","server_port":8388,"method":"chacha20-ietf-poly1305","password":"secret","remarks":"office"}]"""
        val result = SubscriptionParser.parse(json)
        assertEquals(SubscriptionFormat.SIP008_JSON, result.format)
        assertEquals(1, result.parsedCount)
        assertEquals(NodeProtocol.SHADOWSOCKS, result.nodes.single().protocol)
        assertEquals("office", result.nodes.single().name)
    }

    @Test fun parsesBase64EncodedUriSubscription() {
        val source = "trojan://secret@trojan.example.com:443?sni=example.com#trojan-one\nvless://123e4567-e89b-12d3-a456-426614174000@vless.example.com:443#vless-two"
        val encoded = Base64.getEncoder().withoutPadding().encodeToString(source.toByteArray())
        val result = SubscriptionParser.parse(encoded)
        assertEquals(SubscriptionFormat.V2RAY_BASE64, result.format)
        assertEquals(2, result.parsedCount)
        assertEquals(0, result.failedCount)
    }

    @Test fun emptyAndUnknownInputsAreReportedInsteadOfSilentlyDropped() {
        val empty = SubscriptionParser.parse("  ")
        assertEquals(1, empty.failedCount)
        val unknown = SubscriptionParser.parse("not-a-proxy")
        assertEquals(1, unknown.failedCount)
        assertFalse(unknown.errors.isEmpty())
    }
    @Test fun detectsClashYamlWhenProxiesAreNotTheFirstKey() {
        val yaml = """
            mixed-port: 7890
            allow-lan: false
            mode: rule
            proxy-groups:
              - name: AUTO
                type: select
                proxies:
                  - node-a
            proxies:
              - name: node-a
                type: trojan
                server: node.example.com
                port: 443
                password: secret
        """.trimIndent()
        val result = SubscriptionParser.parse(yaml)
        assertEquals(SubscriptionFormat.CLASH_YAML, result.format)
        assertEquals(1, result.parsedCount)
        assertEquals("node.example.com", result.nodes.single().server)
    }

    @Test fun parsesBase64EncodedClashYamlSubscription() {
        val yaml = """
            mixed-port: 7890
            proxies:
              - name: wrapped-clash
                type: trojan
                server: wrapped.example.com
                port: 443
                password: secret
                sni: cdn.example.com
        """.trimIndent()
        val encoded = Base64.getEncoder().withoutPadding().encodeToString(yaml.toByteArray())
        val result = SubscriptionParser.parse(encoded)
        assertEquals(SubscriptionFormat.CLASH_YAML, result.format)
        assertEquals(1, result.parsedCount)
        assertEquals("wrapped.example.com", result.nodes.single().server)
        assertEquals("cdn.example.com", result.nodes.single().sni)
    }

    @Test fun parsesBase64EncodedSingBoxJsonSubscription() {
        val json = """{"outbounds":[{"type":"trojan","tag":"wrapped","server":"wrapped-sb.example.com","server_port":443,"password":"secret","tls":{"enabled":true}}]}"""
        val encoded = Base64.getEncoder().withoutPadding().encodeToString(json.toByteArray())
        val result = SubscriptionParser.parse(encoded)
        assertEquals(SubscriptionFormat.SING_BOX_JSON, result.format)
        assertEquals(1, result.parsedCount)
        assertEquals("wrapped-sb.example.com", result.nodes.single().server)
    }

    @Test fun preservesClashAlpnAndTlsVerificationOptions() {
        val yaml = """
            proxies:
              - name: tls-options
                type: vless
                server: edge.example.com
                port: 443
                uuid: 123e4567-e89b-12d3-a456-426614174000
                tls: true
                skip-cert-verify: true
                alpn:
                  - h2
                  - http/1.1
        """.trimIndent()
        val node = SubscriptionParser.parse(yaml).nodes.single()
        assertEquals("true", node.rawConfig["skip-cert-verify"])
        assertEquals("h2,http/1.1", node.rawConfig["alpn"])
    }

}
