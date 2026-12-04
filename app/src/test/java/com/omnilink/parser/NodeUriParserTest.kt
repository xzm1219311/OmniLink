package com.omnilink.parser

import com.omnilink.data.NodeProtocol
import org.junit.Assert.*
import org.junit.Test
import java.util.Base64

class NodeUriParserTest {
    @Test fun parsesVlessRealityFields() {
        val node = NodeUriParser.parse("vless://11111111-2222-3333-4444-555555555555@example.com:443?type=tcp&security=reality&sni=www.example.com&fp=chrome&flow=xtls-rprx-vision#US-1").getOrThrow()
        assertEquals(NodeProtocol.VLESS, node.protocol)
        assertEquals("example.com", node.server)
        assertEquals(443, node.port)
        assertEquals("11111111-2222-3333-4444-555555555555", node.uuid)
        assertTrue(node.tls)
        assertEquals("www.example.com", node.sni)
        assertEquals("US-1", node.name)
        assertEquals("xtls-rprx-vision", node.flow)
    }

    @Test fun parsesTrojanPasswordAndTlsDefaults() {
        val node = NodeUriParser.parse("trojan://secret@example.net:8443?sni=cdn.example.net#Trojan").getOrThrow()
        assertEquals(NodeProtocol.TROJAN, node.protocol)
        assertEquals("secret", node.password)
        assertTrue(node.tls)
        assertEquals("cdn.example.net", node.sni)
    }

    @Test fun parsesSip002Shadowsocks() {
        val auth = Base64.getEncoder().withoutPadding().encodeToString("chacha20-ietf-poly1305:secret".toByteArray())
        val node = NodeUriParser.parse("ss://$auth@ss.example.org:8388#SS-Node").getOrThrow()
        assertEquals(NodeProtocol.SHADOWSOCKS, node.protocol)
        assertEquals("ss.example.org", node.server)
        assertEquals(8388, node.port)
        assertEquals("chacha20-ietf-poly1305", node.cipher)
        assertEquals("secret", node.password)
    }

    @Test fun parsesVmessJsonBase64() {
        val json = """{"v":"2","ps":"VM-1","add":"vm.example.org","port":"443","id":"11111111-2222-3333-4444-555555555555","aid":"0","net":"ws","tls":"tls","host":"cdn.example.org"}"""
        val encoded = Base64.getEncoder().withoutPadding().encodeToString(json.toByteArray())
        val node = NodeUriParser.parse("vmess://$encoded").getOrThrow()
        assertEquals(NodeProtocol.VMESS, node.protocol)
        assertEquals("vm.example.org", node.server)
        assertEquals(443, node.port)
        assertEquals("VM-1", node.name)
        assertEquals("ws", node.network)
        assertTrue(node.tls)
        assertEquals("cdn.example.org", node.sni)
    }

    @Test fun rejectsMissingPortAndUnknownScheme() {
        assertTrue(NodeUriParser.parse("vless://uuid@example.com").isFailure)
        assertTrue(NodeUriParser.parse("madeup://user@example.com:443").isFailure)
        assertTrue(NodeUriParser.parse("").isFailure)
    }
}
