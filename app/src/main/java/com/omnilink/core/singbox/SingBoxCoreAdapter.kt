package com.omnilink.core.singbox

import com.omnilink.core.CoreAdapter
import com.omnilink.core.CoreCapabilities
import com.omnilink.core.CoreKind
import com.omnilink.core.CoreStartResult
import com.omnilink.core.CoreValidation
import com.omnilink.data.Node

/**
 * Runtime boundary for the Android libbox binding.
 * The concrete Android PlatformInterface/VpnService bridge is intentionally separate
 * from config conversion so it can be integrated and tested without fake success states.
 */
interface SingBoxRuntime {
    suspend fun checkConfig(config: String): Result<Unit>
    suspend fun start(config: String): CoreStartResult
    suspend fun stop()
}

class SingBoxCoreAdapter(
    private val runtime: SingBoxRuntime
) : CoreAdapter {
    override val kind: CoreKind = CoreKind.SING_BOX

    override val capabilities = CoreCapabilities(
        protocols = setOf(
            "shadowsocks", "vmess", "vless", "trojan", "hysteria", "hysteria2",
            "tuic", "socks", "http", "ssh", "anytls"
        ),
        supportsOutboundDetour = true,
        supportsTun = true
    )

    override suspend fun validate(node: Node): CoreValidation {
        val config = when (val built = SingBoxConfigBuilder.build(node)) {
            is SingBoxBuildResult.Success -> built.json
            is SingBoxBuildResult.Unsupported -> return CoreValidation.Unsupported(built.reason)
        }
        val checked = runtime.checkConfig(config)
        return checked.fold(
            onSuccess = { CoreValidation.Supported },
            onFailure = { CoreValidation.Unsupported(it.message ?: "sing-box 配置校验失败") }
        )
    }

    override suspend fun start(config: String): CoreStartResult = runtime.start(config)

    override suspend fun stop() = runtime.stop()

    suspend fun startNode(node: Node): CoreStartResult {
        val config = when (val built = SingBoxConfigBuilder.build(node)) {
            is SingBoxBuildResult.Success -> built.json
            is SingBoxBuildResult.Unsupported -> return CoreStartResult.Failed(built.reason)
        }
        return runtime.start(config)
    }
}
