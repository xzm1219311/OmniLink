package com.omnilink

import android.app.Application
import android.os.Build
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.SetupOptions
import com.omnilink.core.AdapterRegistry
import com.omnilink.core.CoreAdapter
import com.omnilink.core.singbox.AndroidSingBoxRuntime
import com.omnilink.core.singbox.SingBoxCoreAdapter
import java.io.File
import java.util.Locale

/** Initializes the embedded sing-box runtime once for the app process. */
class OmniLinkApplication : Application() {
    lateinit var coreAdapters: AdapterRegistry
        private set
    override fun onCreate() {
        super.onCreate()
        val workingDir = File(filesDir, "sing-box").apply { mkdirs() }
        val tempDir = File(cacheDir, "sing-box").apply { mkdirs() }
        Libbox.setLocale(Locale.getDefault().toLanguageTag())
        coreAdapters = AdapterRegistry(listOf(SingBoxCoreAdapter(AndroidSingBoxRuntime(this))))
        Libbox.setup(
            SetupOptions().apply {
                basePath = filesDir.absolutePath
                workingPath = workingDir.absolutePath
                tempPath = tempDir.absolutePath
                logMaxLines = 2000
                debug = BuildConfig.DEBUG
                appVersion = BuildConfig.VERSION_CODE.toString()
                appMarketingVersion = BuildConfig.VERSION_NAME
                platformMetadata = """{"os":"Android","sdk":${Build.VERSION.SDK_INT},"manufacturer":"${Build.MANUFACTURER}","model":"${Build.MODEL}"}"""
            }
        )
    }
}
