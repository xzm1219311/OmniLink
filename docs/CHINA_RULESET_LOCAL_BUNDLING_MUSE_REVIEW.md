# OmniLink China Rule-Set Local Bundling — Muse Review Report

Date: 2026-12-05
Repository: xzm1219311/OmniLink
Scope: eliminate startup-time GitHub Raw downloads for default China-direct routing.

## 1. Root cause confirmed

The previous `RoutingPolicy.kt` default rule mode emitted two remote binary rule sets:
- `geosite-cn` from SagerNet/sing-geosite `rule-set/geosite-cn.srs`
- `geoip-cn` from SagerNet/sing-geoip `rule-set/geoip-cn.srs`

Both used `download_detour: direct` and `update_interval: 24h`. The default policy is `RULE` with `chinaDirect=true`. Therefore first startup depended on direct access to raw.githubusercontent.com before the proxy service could establish. This matches the reported startup failure and explains why changing nodes could not fix it.

## 2. Implementation now committed

### Routing configuration
`SingBoxRoutingBuilder` now emits, for default China-direct rule mode:
- `type: local`
- `format: binary`
- `path: __OMNILINK_RULESET_DIR__/geosite-cn.srs`
- `path: __OMNILINK_RULESET_DIR__/geoip-cn.srs`

No URL, `download_detour`, or `update_interval` is emitted. Single-node and multi-hop configurations both use the same routing builder, so both receive local rule sets. Global proxy and global direct modes still omit the rule-set list.

### APK asset generation
The Android Gradle build task `prepareBundledRuleSets` downloads the upstream files from immutable commit URLs during the build, verifies each file's exact byte length and Git blob SHA-1, then places them in the generated Android assets directory:
- `assets/rule-sets/geosite-cn.srs`
- `assets/rule-sets/geoip-cn.srs`
- `assets/rule-sets/version.txt`

This is a build-time fetch only. The Android app does not download these files at runtime. CI also inspects the built APK ZIP directory and fails if either SRS asset or the version file is absent.

### Runtime installation
Before native config validation/start, `BundledRuleSetAssets` copies both assets to:
`<app filesDir>/rule-sets/`

It writes a version marker and recopies the pair when the pinned version changes or either file is missing. The generated config's marker path is replaced with the absolute app-private path before `Libbox.checkConfig` and before the service receives the config.

Global proxy/direct configurations contain no marker; the runtime leaves those configurations unchanged and does not require rule-set installation.

### User-facing failure message
If a future native startup exception mentions rule-set initialization, the VPN service reports a short Chinese explanation rather than exposing the full raw initialization error in the UI. The detailed exception remains in Android log output.

## 3. Pinned source provenance and sizes

| File | Upstream | Pinned commit | Git blob SHA-1 | Exact size |
|---|---|---|---|---:|
| geosite-cn.srs | SagerNet/sing-geosite | `6a07e500616ab8ba722a4bdcdf5d0b75b688f17d` | `beed0be32b59fd2531084806877f6621966873a8` | 60,938 B |
| geoip-cn.srs | SagerNet/sing-geoip | `66c864fcfe1535549e0658569cb514dbd35756ba` | `d1afa5a327a469bbcca65151989a44974aa1330e` | 34,259 B |

Combined raw source payload: **95,197 bytes (~93.0 KiB)**. This is the uncompressed payload size; actual APK compressed-size delta must be measured from the completed APK and compared with a baseline build. Do not report the raw payload as the exact APK size increase.

A provenance notice is included at `app/src/main/assets/rule-sets/NOTICE.txt`.

## 4. Core version and binary-format compatibility — explicit verification needed

- Android dependency: `com.github.singbox-android:libbox:1.14.7`.
- Config format: local rule set, `format: binary`, `.srs` path. Official sing-box rule-set documentation supports local files with `type: local`, `format: binary`, and `path`.
- Upstream generator repositories' checked-in `go.mod` files currently declare:
  - sing-geosite: `github.com/sagernet/sing-box v1.9.5-0.20240912063220-bed673aa630c`
  - sing-geoip: `github.com/sagernet/sing-box v1.9.7`

Important: these are the upstream generator dependency versions, not the Android runtime version. The current source files are upstream-produced SRS binaries. This report does **not** claim that their internal SRS binary format has already been validated by libbox 1.14.7. Muse must download the exact pinned files and run the official sing-box/libbox 1.14.7 native config check against both local rule sets. If there is any incompatibility, regenerate/compile both SRS files with sing-box 1.14.7 and pin those outputs instead.

## 5. Tests added

- Default China-direct routing asserts exactly two rule sets, both `local` and `binary`, with local marker paths and no URL/download detour.
- Snapshot assertion confirms generated routing JSON contains no `raw.githubusercontent.com` dependency.
- Existing global-mode test asserts global proxy/direct behavior still omits rule sets.
- CI packaging step checks that both exact asset paths and the version file exist inside the APK.
- Build task checks exact source sizes and Git blob SHA-1 values before including the files.

Limitations:
- JVM unit tests do not boot an Android TUN or a real sing-box router.
- The Android runtime now installs assets and calls `Libbox.checkConfig` before launching the service, but CI does not execute that Android service path.
- The offline regression is therefore proven at the generated-config/packaging level only until Muse's native 1.14.7 check and later Android device test.

## 6. Muse review checklist

Please inspect current main and independently verify:

1. Default `RoutingPolicy()` output uses only local rule sets; no remote URL remains.
2. Both single-node and chain builders share this route output.
3. Global proxy and global direct modes remain unchanged and do not require assets.
4. APK actually contains both SRS files under `assets/rule-sets/`.
5. Runtime copies both files into app-private storage before `Libbox.checkConfig` and passes absolute local paths to libbox.
6. Cold start and subsequent starts handle missing/corrupt/version-changed files safely.
7. Both pinned SRS files are accepted by official sing-box/libbox 1.14.7. Report their actual SRS binary format/version if the tool exposes it.
8. With raw.githubusercontent.com blocked at runtime, native config validation/router initialization does not attempt any remote rule-set request.
9. The build-time source download and SHA-1 verification work in CI.
10. Measure actual APK size delta; current 95,197-byte value is only the raw uncompressed rule-set payload.

## 7. CI and release boundary

The latest workflow run at report creation is Android CI #195 for commit `0a5b270e56e85d4f3b5e08356308d5e5ad7fbc9c`, still pending. Subsequent report/notice commits may trigger a newer run. Check the latest run on the Actions page before declaring CI green.

Do not distribute this APK for user testing until:
- CI is green,
- APK asset packaging assertions pass,
- Muse confirms both SRS files are accepted by sing-box 1.14.7.

No real user subscription URL or token was accessed for this work.
