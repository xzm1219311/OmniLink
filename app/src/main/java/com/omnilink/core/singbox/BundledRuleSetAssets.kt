package com.omnilink.core.singbox

import android.content.Context
import java.io.File

/** Installs pinned binary rule sets into app-private storage before libbox config validation. */
object BundledRuleSetAssets {
    const val RULE_SET_VERSION = "geosite:6a07e500616ab8ba722a4bdcdf5d0b75b688f17d;geoip:66c864fcfe1535549e0658569cb514dbd35756ba"
    private const val DIRECTORY_NAME = "rule-sets"

    @Synchronized
    fun install(context: Context): File {
        val directory = File(context.filesDir, DIRECTORY_NAME)
        check(directory.exists() || directory.mkdirs()) { "无法创建国内规则集目录" }
        val versionFile = File(directory, "version.txt")
        val installedVersion = versionFile.takeIf { it.isFile }?.readText()?.trim()
        val names = listOf("geosite-cn.srs", "geoip-cn.srs")
        val complete = installedVersion == RULE_SET_VERSION &&
            names.all { File(directory, it).isFile && File(directory, it).length() > 0L }
        if (!complete) {
            names.forEach { name ->
                val temporary = File(directory, "$name.tmp")
                context.assets.open("$DIRECTORY_NAME/$name").use { input ->
                    temporary.outputStream().use { output -> input.copyTo(output) }
                }
                check(temporary.length() > 0L) { "内置规则集文件为空：$name" }
                val destination = File(directory, name)
                if (destination.exists()) check(destination.delete()) { "无法替换规则集文件：$name" }
                check(temporary.renameTo(destination)) { "无法安装规则集文件：$name" }
            }
            val versionTemp = File(directory, "version.txt.tmp")
            versionTemp.writeText(RULE_SET_VERSION)
            if (versionFile.exists()) check(versionFile.delete()) { "无法更新规则集版本标记" }
            check(versionTemp.renameTo(versionFile)) { "无法保存规则集版本标记" }
        }
        return directory
    }

    fun prepareConfig(context: Context, config: String): String {
        val directory = install(context)
        val prefix = SingBoxRoutingBuilder.LOCAL_RULE_SET_PATH_PREFIX
        check(config.contains(prefix)) { "配置未包含本地规则集路径标记" }
        return config.replace("\\"$prefix/", "\\"${directory.absolutePath}/")
    }
}
