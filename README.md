# OmniLink

Android-first proxy client built with Kotlin, Jetpack Compose, and the sing-box Android binding.

## Implemented modules

- **Android VPN runtime:** one app-owned `VpnService`, sing-box `libbox 1.14.7` adapter, TUN setup, default-network monitoring, connection-owner lookup, route include/exclude handling, and foreground lifecycle.
- **Node model and storage:** normalized node records, Android Keystore-backed encrypted persistence, manual entry, and node import.
- **Subscription management:** encrypted HTTPS subscription profiles, manual refresh, source-owned node replacement, duplicate-safe merge, and WorkManager scheduled refresh (15-minute minimum interval, network-constrained). Subscription parsing supports Clash/Mihomo YAML, sing-box JSON, SIP008 JSON, Base64 URI lists, Base64-wrapped YAML/JSON, gzip responses, and bounded HTTP fetching. Parsing support does not mean every parsed protocol can be started.
- **Outbound conversion:** conservative sing-box outbound generation for protocols with the required fields. Unsupported or incomplete protocols fail explicitly rather than generating guessed configs.
- **Automatic proxy chains:** configurable 2–5-hop UI with up to 20 candidate nodes per hop; each hop uses sing-box `urltest`, and later-hop candidates dial through the previous hop's selected group. Probe URL, test interval, and switch tolerance are configurable and validated before config generation.
- **Routing and DNS:** global proxy, rule routing, global direct, private-network bypass, China rule sets, custom domain/IP-CIDR/package rules, DNS hijacking, direct node/probe resolution, and proxy-routed remote DNS.
- **Connection diagnostics:** in-app public exit-IP check using the current Android network route, with HTTPS endpoint fallback.
- **Wallpaper library:** user-selected photos and videos, persistent document URI access, preview/removal, sequential or random rotation, configurable interval, video loop, mute control, and lifecycle-aware pause.

## Verification status

GitHub Actions runs unit tests and builds an ARM64 debug APK. A successful CI run verifies compilation and unit tests only; it does **not** prove real-device traffic forwarding, multi-hop exit IP, DNS leak behavior, failover under live network loss, or video playback on every device.

Physical-device acceptance is still required for:
- Single-node TCP/UDP traffic and DNS resolution.
- Two-hop chain traffic, selected candidate failover, and external exit IP.
- Network handover and recovery.
- Exit-IP check must be compared with the expected proxy egress on the physical device.
- Subscription compatibility against real-world providers.
- Photo/video URI persistence, playback, rotation, and battery behavior.

## Current limitations

- Native ABI packaging currently targets `arm64-v8a`.
- Parser coverage is broader than outbound conversion; some protocols are intentionally rejected until all required fields and runtime behavior are supported.
- Multi-hop configuration is validated by the embedded sing-box library at startup; actual multi-hop traffic, live failover, and exit-IP behavior still require physical-device acceptance.
- Background subscription refresh is best-effort: Android battery and background execution policies can delay WorkManager runs.
- Wallpaper media remains in the Android document provider; OmniLink stores persisted URI grants rather than copying media into app storage.

## Build

Open the project in Android Studio with JDK 17, sync Gradle, and build the `debug` variant.

CI command:

```bash
gradle --no-daemon clean testDebugUnitTest assembleDebug
```

## Licensing

OmniLink application source is licensed under Apache-2.0. The bundled Android sing-box binding is GPL-3.0-or-later; distribution of builds must comply with the binding's license and notices. Other third-party dependencies retain their respective licenses.
