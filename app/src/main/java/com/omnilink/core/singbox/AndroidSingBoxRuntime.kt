package com.omnilink.core.singbox

import android.content.Context
import android.content.Intent
import android.os.Build
import com.omnilink.core.CoreStartResult
import com.omnilink.vpn.OmniVpnService

/** Android implementation that delegates all TUN ownership to OmniVpnService. */
class AndroidSingBoxRuntime(context: Context) : SingBoxRuntime {
    private val appContext = context.applicationContext

    override suspend fun start(config: String): CoreStartResult {
        val validation = LibboxConfigValidator.validate(config)
        if (validation.isFailure) {
            return CoreStartResult.Failed(validation.exceptionOrNull()?.message ?: "sing-box 配置校验失败")
        }
        return try {
            val intent = Intent(appContext, OmniVpnService::class.java)
                .putExtra(OmniVpnService.EXTRA_CONFIG, config)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) appContext.startForegroundService(intent)
            else appContext.startService(intent)
            CoreStartResult.Starting
        } catch (e: Exception) {
            CoreStartResult.Failed(e.message ?: "无法启动 sing-box 服务")
        }
    }

    override suspend fun stop() {
        appContext.stopService(Intent(appContext, OmniVpnService::class.java))
    }
}
