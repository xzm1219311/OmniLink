import java.net.URL
import java.security.MessageDigest

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}
val generatedRuleSetAssets = layout.buildDirectory.dir("generated/omnilink-rule-sets")
val prepareBundledRuleSets = tasks.register("prepareBundledRuleSets") {
    val outputDirectory = generatedRuleSetAssets.get().asFile
    outputs.dir(outputDirectory)
    doLast {
        data class PinnedRuleSet(val name: String, val url: String, val gitBlobSha1: String, val size: Long)
        val pinned = listOf(
            PinnedRuleSet("geosite-cn.srs", "https://raw.githubusercontent.com/SagerNet/sing-geosite/6a07e500616ab8ba722a4bdcdf5d0b75b688f17d/rule-set/geosite-cn.srs", "beed0be32b59fd2531084806877f6621966873a8", 60938L),
            PinnedRuleSet("geoip-cn.srs", "https://raw.githubusercontent.com/SagerNet/sing-geoip/66c864fcfe1535549e0658569cb514dbd35756ba/rule-set/geoip-cn.srs", "d1afa5a327a469bbcca65151989a44974aa1330e", 34259L)
        )
        val assetDirectory = outputDirectory.resolve("rule-sets")
        assetDirectory.mkdirs()
        pinned.forEach { item ->
            val destination = assetDirectory.resolve(item.name)
            val connection = URL(item.url).openConnection().apply {
                connectTimeout = 20000
                readTimeout = 30000
            }
            val bytes = connection.getInputStream().use { it.readBytes() }
            check(bytes.size.toLong() == item.size) {
                "${item.name} size mismatch: expected ${item.size}, got ${bytes.size}"
            }
            val digest = MessageDigest.getInstance("SHA-1")
            digest.update("blob ${bytes.size}\u0000".toByteArray(Charsets.UTF_8))
            val actualBlobSha1 = digest.digest(bytes).joinToString("") { "%02x".format(it) }
            check(actualBlobSha1 == item.gitBlobSha1) {
                "${item.name} Git blob SHA-1 mismatch: expected ${item.gitBlobSha1}, got $actualBlobSha1"
            }
            destination.writeBytes(bytes)
        }
        assetDirectory.resolve("version.txt").writeText(
            "geosite=6a07e500616ab8ba722a4bdcdf5d0b75b688f17d\ngeoip=66c864fcfe1535549e0658569cb514dbd35756ba"
        )
    }
}

android {
    sourceSets.getByName("main").assets.srcDir(generatedRuleSetAssets)
    namespace = "com.omnilink"
    compileSdk = 35
    defaultConfig {
        applicationId = "com.omnilink"
        minSdk = 26
        targetSdk = 35
        versionCode = 1
        versionName = "0.1.0"
        // Target ARM64 Android devices; omit unused x86 native core binaries.
        ndk { abiFilters += listOf("arm64-v8a") }
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}
tasks.named("preBuild").configure {
    dependsOn(prepareBundledRuleSets)
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.02.00"))
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.7")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.7")
    implementation("androidx.navigation:navigation-compose:2.8.8")
    implementation("androidx.work:work-runtime-ktx:2.10.0")
    implementation("androidx.media3:media3-exoplayer:1.5.1")
    implementation("androidx.media3:media3-ui:1.5.1")
    implementation("io.coil-kt:coil-compose:2.7.0")

    // Safe YAML 1.1/JSON-subset parser for Clash, mihomo, sing-box and SIP008.
    implementation("org.yaml:snakeyaml:2.4")

    // Android sing-box binding. libbox is GPL-3.0-or-later and ships native ABIs.
    implementation("com.github.singbox-android:libbox:1.14.7")

    testImplementation("junit:junit:4.13.2")
    debugImplementation("androidx.compose.ui:ui-tooling")
}
