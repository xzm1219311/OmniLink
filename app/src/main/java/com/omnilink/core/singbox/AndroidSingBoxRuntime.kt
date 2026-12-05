package com.omnilink.core.singbox

import android.content.Context
import android.content.Intent
import android.os.Build
import android.net.VpnService
import com.omnilink.core.CoreStartResult
import com.omnilink.vpn.OmniVpnService

/** Android implementation that delegates all TUN ownership to OmniVpnService. */
class AndroidSingBoxRuntime(context: Context) : SingBoxRuntime {
    private val appContext = context.applicationContext

    override suspend fun start(config: String): CoreStartResult {
        if (VpnService.prepare(appContext) != null) {
            return CoreStartResult.Failed("尚未取得 Android VPN 授权")
        }
        return try {
            writeStartupStage("runtime_prepare_local_rule_sets")
            val preparedConfig = BundledRuleSetAssets.prepareConfig(appContext, config)
            writeStartupStage("runtime_validate_config")
            val validation = LibboxConfigValidator.validate(preparedConfig)
            if (validation.isFailure) {
                return CoreStartResult.Failed(validation.exceptionOrNull()?.message ?: "sing-box 配置校验失败")
            }
            writeStartupStage("runtime_start_vpn_service")
            val intent = Intent(appContext, OmniVpnService::class.java)
                .putExtra(OmniVpnService.EXTRA_CONFIG, preparedConfig)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) appContext.startForegroundService(intent)
            else appContext.startService(intent)
            CoreStartResult.Starting
        } catch (e: Throwable) {
            writeStartupStage("runtime_caught_${e.javaClass.simpleName}: ${e.message ?: "no_message"}")
            CoreStartResult.Failed(e.message ?: "无法启动 sing-box 服务")
        }
    }

    private fun writeStartupStage(stage: String) {
        runCatching {
            java.io.File(appContext.filesDir, "last-vpn-startup-stage.txt")
                .writeText("${System.currentTimeMillis()}\\n$stage")
        }
    }

    override suspend fun stop() {
        appContext.stopService(Intent(appContext, OmniVpnService::class.java))
    }
}
