package com.omnilink.vpn

import android.content.Intent
import android.net.VpnService
import android.os.IBinder
import android.os.ParcelFileDescriptor

/**
 * Single owner of Android's VPN lifecycle.
 * No TUN is established until a real core adapter can consume and forward traffic.
 */
class OmniVpnService : VpnService() {
    private var tunInterface: ParcelFileDescriptor? = null

    override fun onBind(intent: Intent?): IBinder? = super.onBind(intent)

    override fun onRevoke() {
        closeTun()
        stopSelf()
        super.onRevoke()
    }

    override fun onDestroy() {
        closeTun()
        super.onDestroy()
    }

    private fun closeTun() {
        runCatching { tunInterface?.close() }
        tunInterface = null
    }
}
