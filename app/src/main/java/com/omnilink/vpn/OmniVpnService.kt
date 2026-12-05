package com.omnilink.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Intent
import android.net.VpnService
import android.net.IpPrefix
import android.content.pm.PackageManager.NameNotFoundException
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.system.OsConstants
import android.os.Build
import android.os.IBinder
import android.os.Process
import android.os.ParcelFileDescriptor
import java.util.concurrent.atomic.AtomicBoolean
import android.util.Log
import io.nekohasekai.libbox.*
import java.net.NetworkInterface as JavaNetworkInterface
import java.net.InetSocketAddress
import java.net.InetAddress

/** Android VPN owner and sing-box CommandServer bridge. */
class OmniVpnService : VpnService(), PlatformInterface, CommandServerHandler {
    companion object {
        const val ACTION_STATE = "com.omnilink.vpn.STATE"
        const val EXTRA_STATE = "state"
        const val EXTRA_MESSAGE = "message"
        const val EXTRA_CONFIG = "config"
        const val STATE_STARTING = "starting"
        const val STATE_STARTED = "started"
        const val STATE_STOPPED = "stopped"
        const val STATE_ERROR = "error"
        @Volatile var lastState: String = STATE_STOPPED
            private set
        @Volatile var lastMessage: String? = null
            private set
        private const val CHANNEL_ID = "omnilink_vpn"
        private const val NOTIFICATION_ID = 4102

        private fun markStage(context: android.content.Context, stage: String) {
            runCatching {
                val file = java.io.File(context.filesDir, "last-vpn-startup-stage.txt")
                file.writeText("${System.currentTimeMillis()}\\n$stage")
            }.onFailure { Log.e("OmniLinkVPN", "Unable to persist startup stage", it) }
            Log.i("OmniLinkVPN", "STARTUP_STAGE=$stage")
        }

        fun publish(context: android.content.Context, state: String, message: String? = null) {
            lastState = state
            lastMessage = message
            context.sendBroadcast(Intent(ACTION_STATE).setPackage(context.packageName).apply {
                putExtra(EXTRA_STATE, state)
                putExtra(EXTRA_MESSAGE, message)
            })
        }
    }

    @Volatile private var commandServer: CommandServer? = null
    @Volatile private var stopRequested = false
    private var tunInterface: ParcelFileDescriptor? = null
    @Volatile private var stopping = false
    private val startupInProgress = AtomicBoolean(false)
    @Volatile private var defaultNetworkCallback: ConnectivityManager.NetworkCallback? = null
    @Volatile private var defaultNetworkListener: InterfaceUpdateListener? = null
    @Volatile private var defaultNetwork: android.net.Network? = null

    override fun onCreate() {
        super.onCreate()
        lastState = STATE_STOPPED
        lastMessage = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "OmniLink VPN", NotificationManager.IMPORTANCE_LOW)
            )
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val config = intent?.getStringExtra(EXTRA_CONFIG)
        if (config.isNullOrBlank()) {
            publish(this, STATE_ERROR, "缺少 sing-box 配置")
            stopSelf(startId)
            return START_NOT_STICKY
        }
        if (commandServer != null || !startupInProgress.compareAndSet(false, true)) return START_NOT_STICKY
        stopRequested = false
        startForeground(NOTIFICATION_ID, notification("正在启动代理"))
        publish(this, STATE_STARTING)
        markStage(this, "service_thread_started")
        Thread {
            try {
                markStage(this, "service_libbox_check_config")
                Libbox.checkConfig(config)
                if (stopRequested) return@Thread
                markStage(this, "service_command_server_construct")
                val server = CommandServer(this, this)
                commandServer = server
                markStage(this, "service_command_server_start")
                server.start()
                if (stopRequested) {
                    runCatching { server.close() }
                    return@Thread
                }
                markStage(this, "service_start_or_reload")
                server.startOrReloadService(config, OverrideOptions())
                if (stopRequested) {
                    runCatching { server.closeService() }
                    runCatching { server.close() }
                    return@Thread
                }
                markStage(this, "service_started")
                publish(this, STATE_STARTED)
                getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, notification("代理已启动"))
            } catch (e: Throwable) {
                markStage(this, "service_caught_${e.javaClass.simpleName}: ${e.message ?: "no_message"}")
                Log.e("OmniLinkVPN", "sing-box start failed", e)
                runCatching { commandServer?.closeService() }
                runCatching { commandServer?.close() }
                commandServer = null
                closeTun()
                if (!stopRequested) {
                    publish(this, STATE_ERROR, friendlyStartupError(e))
                    stopForeground(STOP_FOREGROUND_REMOVE)
                    stopSelf(startId)
                }
            } finally {
                startupInProgress.set(false)
            }
        }.start()
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = super.onBind(intent)

    override fun onRevoke() {
        stopCore("VPN 授权已撤销")
        super.onRevoke()
    }

    override fun onDestroy() {
        stopCore("代理已停止")
        super.onDestroy()
    }

    private fun stopCore(message: String) {
        if (stopping) return
        stopping = true
        stopRequested = true
        runCatching { commandServer?.closeService() }
        runCatching { commandServer?.close() }
        commandServer = null
        closeTun()
        stopForeground(STOP_FOREGROUND_REMOVE)
        // Keep startup failures visible; onDestroy follows stopSelf after STATE_ERROR.
        if (lastState != STATE_ERROR) publish(this, STATE_STOPPED, message)
        stopping = false
    }

    private fun closeTun() {
        runCatching { tunInterface?.close() }
        tunInterface = null
    }

    private fun friendlyStartupError(error: Throwable): String {
        val detail = generateSequence(error) { it.cause }
            .mapNotNull { it.message }
            .joinToString(" ")
        return if (detail.contains("rule-set", ignoreCase = true) || detail.contains("rule_set", ignoreCase = true)) {
            "国内分流规则集初始化失败。请检查应用文件完整性或重新安装 OmniLink；详细信息已写入诊断日志。"
        } else {
            error.message ?: "sing-box 启动失败"
        }
    }

    private fun notification(text: String): Notification =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
                .setContentTitle("OmniLink").setContentText(text)
                .setSmallIcon(android.R.drawable.stat_sys_warning).setOngoing(true).build()
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setContentTitle("OmniLink").setContentText(text)
                .setSmallIcon(android.R.drawable.stat_sys_warning).setOngoing(true).build()
        }

    // CommandServerHandler
    override fun serviceStop() { stopCore("sing-box 请求停止"); stopSelf() }
    override fun serviceReload() = Unit
    override fun getSystemProxyStatus(): SystemProxyStatus? = null
    override fun setSystemProxyEnabled(isEnabled: Boolean) = Unit
    override fun triggerNativeCrash() = Unit
    override fun writeDebugMessage(message: String?) { Log.d("sing-box", message.orEmpty()) }
    override fun connectSSHAgent(): Int = -1
    override fun sendNotification(notification: io.nekohasekai.libbox.Notification) = Unit
    override fun cancelNotification(identifier: String, typeID: Int) = Unit

    // PlatformInterface
    override fun usePlatformAutoDetectInterfaceControl(): Boolean = true
    override fun autoDetectInterfaceControl(fd: Int) { protect(fd) }

    override fun openTun(options: TunOptions): Int {
        markStage(this, "open_tun_entered")
        check(prepare(this) == null) { "Android VPN permission is missing" }
        val builder = Builder().setSession("OmniLink").setMtu(options.mtu)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) builder.setMetered(false)

        val ipv4 = options.inet4Address
        while (ipv4.hasNext()) {
            val address = ipv4.next()
            builder.addAddress(address.address(), address.prefix())
        }
        val ipv6 = options.inet6Address
        while (ipv6.hasNext()) {
            val address = ipv6.next()
            builder.addAddress(address.address(), address.prefix())
        }

        if (options.autoRoute) {
            if (options.dnsMode.value != Libbox.DNSModeDisabled) {
                val dns = options.dnsServerAddress
                while (dns.hasNext()) builder.addDnsServer(dns.next())
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val ipv4Routes = options.inet4RouteAddress
                if (ipv4Routes.hasNext()) {
                    while (ipv4Routes.hasNext()) builder.addRoute(toAndroidIpPrefix(ipv4Routes.next()))
                } else if (options.inet4Address.hasNext()) {
                    builder.addRoute("0.0.0.0", 0)
                }

                val ipv6Routes = options.inet6RouteAddress
                if (ipv6Routes.hasNext()) {
                    while (ipv6Routes.hasNext()) builder.addRoute(toAndroidIpPrefix(ipv6Routes.next()))
                } else if (options.inet6Address.hasNext()) {
                    builder.addRoute("::", 0)
                }

                val ipv4Excludes = options.inet4RouteExcludeAddress
                while (ipv4Excludes.hasNext()) builder.excludeRoute(toAndroidIpPrefix(ipv4Excludes.next()))
                val ipv6Excludes = options.inet6RouteExcludeAddress
                while (ipv6Excludes.hasNext()) builder.excludeRoute(toAndroidIpPrefix(ipv6Excludes.next()))
            } else {
                val ipv4Routes = options.inet4RouteRange
                while (ipv4Routes.hasNext()) {
                    val address = ipv4Routes.next()
                    builder.addRoute(address.address(), address.prefix())
                }
                val ipv6Routes = options.inet6RouteRange
                while (ipv6Routes.hasNext()) {
                    val address = ipv6Routes.next()
                    builder.addRoute(address.address(), address.prefix())
                }
            }

            val includedApps = options.includePackage
            while (includedApps.hasNext()) {
                val packageName = includedApps.next()
                try {
                    builder.addAllowedApplication(packageName)
                } catch (e: NameNotFoundException) {
                    Log.w("OmniLinkVPN", "忽略不存在的允许应用：$packageName", e)
                }
            }
            val excludedApps = options.excludePackage
            while (excludedApps.hasNext()) {
                val packageName = excludedApps.next()
                try {
                    builder.addDisallowedApplication(packageName)
                } catch (e: NameNotFoundException) {
                    Log.w("OmniLinkVPN", "忽略不存在的排除应用：$packageName", e)
                }
            }
        }

        markStage(this, "open_tun_establish")
        val pfd = builder.establish() ?: error("Android refused to establish the VPN TUN")
        markStage(this, "open_tun_established")
        closeTun()
        tunInterface = pfd
        return pfd.fd
    }

    override fun findConnectionOwner(ipProtocol: Int, sourceAddress: String, sourcePort: Int, destinationAddress: String, destinationPort: Int): ConnectionOwner {
        val owner = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val uid = getSystemService(ConnectivityManager::class.java).getConnectionOwnerUid(
                ipProtocol,
                InetSocketAddress(sourceAddress, sourcePort),
                InetSocketAddress(destinationAddress, destinationPort)
            )
            check(uid != Process.INVALID_UID) { "找不到连接所属应用" }
            ConnectionOwner().apply { userId = uid }
        } else {
            Libbox.findConnectionOwner(ipProtocol, sourceAddress, sourcePort, destinationAddress, destinationPort)
        }
        val packages = packageManager.getPackagesForUid(owner.userId)
        owner.userName = packages?.firstOrNull().orEmpty()
        owner.setAndroidPackageNames(StringArray(packages?.toList()?.iterator() ?: emptyList<String>().iterator()))
        return owner
    }

    override fun startDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        closeDefaultInterfaceMonitor(listener)
        val manager = getSystemService(ConnectivityManager::class.java)
        defaultNetworkListener = listener
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: android.net.Network) {
                defaultNetwork = network
                publishDefaultInterface(network, listener)
            }

            override fun onLinkPropertiesChanged(
                network: android.net.Network,
                linkProperties: android.net.LinkProperties
            ) {
                if (network == defaultNetwork) publishDefaultInterface(network, listener, linkProperties)
            }

            override fun onLost(network: android.net.Network) {
                if (network == defaultNetwork) {
                    defaultNetwork = null
                    listener.updateDefaultInterface("", -1, false, false)
                }
            }
        }
        defaultNetworkCallback = callback
        manager.registerDefaultNetworkCallback(callback)
        manager.activeNetwork?.let {
            defaultNetwork = it
            publishDefaultInterface(it, listener)
        }
    }

    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        val callback = defaultNetworkCallback
        if (callback != null) {
            runCatching { getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(callback) }
        }
        defaultNetworkCallback = null
        defaultNetworkListener = null
        defaultNetwork = null
    }

    private fun publishDefaultInterface(
        network: android.net.Network,
        listener: InterfaceUpdateListener,
        linkProperties: android.net.LinkProperties? = getSystemService(ConnectivityManager::class.java).getLinkProperties(network)
    ) {
        val interfaceName = linkProperties?.interfaceName
        if (interfaceName.isNullOrBlank()) return
        val index = runCatching { JavaNetworkInterface.getByName(interfaceName)?.index ?: -1 }.getOrDefault(-1)
        if (index > 0) listener.updateDefaultInterface(interfaceName, index, false, false)
    }
    override fun getInterfaces(): NetworkInterfaceIterator {
        val manager = getSystemService(ConnectivityManager::class.java)
        val javaInterfaces = JavaNetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
        val result = manager.allNetworks.mapNotNull { network ->
            val properties = manager.getLinkProperties(network) ?: return@mapNotNull null
            val capabilities = manager.getNetworkCapabilities(network) ?: return@mapNotNull null
            val javaInterface = javaInterfaces.firstOrNull { it.name == properties.interfaceName } ?: return@mapNotNull null
            io.nekohasekai.libbox.NetworkInterface().apply {
                name = javaInterface.name
                index = javaInterface.index
                mtu = runCatching { javaInterface.mtu }.getOrDefault(1500)
                addresses = StringArray(javaInterface.interfaceAddresses.map { address ->
                    "${address.address.hostAddress}/${address.networkPrefixLength}"
                }.iterator())
                dnsServer = StringArray(properties.dnsServers.mapNotNull { it.hostAddress }.iterator())
                gateway = StringArray(properties.routes.filter { it.destination.prefixLength == 0 }
                    .mapNotNull { it.gateway?.hostAddress }.iterator())
                type = when {
                    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> Libbox.InterfaceTypeWIFI
                    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> Libbox.InterfaceTypeCellular
                    capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> Libbox.InterfaceTypeEthernet
                    else -> Libbox.InterfaceTypeOther
                }
                metered = !capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
                flags = if (capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
                    OsConstants.IFF_UP or OsConstants.IFF_RUNNING
                } else 0
                if (javaInterface.isLoopback) flags = flags or OsConstants.IFF_LOOPBACK
                if (javaInterface.isPointToPoint) flags = flags or OsConstants.IFF_POINTOPOINT
                if (runCatching { javaInterface.supportsMulticast() }.getOrDefault(false)) {
                    flags = flags or OsConstants.IFF_MULTICAST
                }
            }
        }
        return NetworkInterfaceArray(result.iterator())
    }
    override fun underNetworkExtension(): Boolean = false
    override fun includeAllNetworks(): Boolean = false
    override fun clearDNSCache() = Unit
    override fun readWIFIState(): WIFIState? = null
    override fun localDNSTransport(): LocalDNSTransport? = null
    override fun startNeighborMonitor(listener: NeighborUpdateListener?) = Unit
    override fun closeNeighborMonitor(listener: NeighborUpdateListener?) = Unit
    override fun usePlatformShell(): Boolean = false
    override fun checkPlatformShell() { error("Platform shell is unavailable") }
    override fun openShellSession(user: PlatformUser?, command: String?, environ: StringIterator?, term: String?, rows: Int, cols: Int): ShellSession =
        throw UnsupportedOperationException("Platform shell is unavailable")
    override fun readSystemSSHHostKey(): String = throw UnsupportedOperationException("SSH host key lookup is unavailable")
    override fun lookupSFTPServer(): String = throw UnsupportedOperationException("SFTP is unavailable")
    override fun tailscaleHostname(): String = "OmniLink Android"
    override fun usePlatformBridge(): Boolean = false
    override fun createBridge(options: BridgeOptions?): BridgeSession =
        throw UnsupportedOperationException("Platform bridge is unavailable")
    override fun lookupUser(username: String?): PlatformUser =
        throw UnsupportedOperationException("User lookup is unavailable")
    override fun registerMyInterface(name: String?) = Unit

    private fun toAndroidIpPrefix(route: RoutePrefix): IpPrefix =
        IpPrefix(InetAddress.getByName(route.address()), route.prefix())

    private class NetworkInterfaceArray(private val iterator: Iterator<io.nekohasekai.libbox.NetworkInterface>) : NetworkInterfaceIterator {
        override fun hasNext(): Boolean = iterator.hasNext()
        override fun next(): io.nekohasekai.libbox.NetworkInterface = iterator.next()
    }

    private class StringArray(private val iterator: Iterator<String>) : StringIterator {
        override fun len(): Int = 0
        override fun hasNext(): Boolean = iterator.hasNext()
        override fun next(): String = iterator.next()
    }
}
