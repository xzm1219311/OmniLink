package com.omnilink.vpn

import android.content.Intent
import android.net.VpnService
import android.os.IBinder

/** Single VPN ownership point. This scaffold does not establish a TUN interface yet. */
class OmniVpnService : VpnService() {
    override fun onBind(intent: Intent?): IBinder? = super.onBind(intent)
}
