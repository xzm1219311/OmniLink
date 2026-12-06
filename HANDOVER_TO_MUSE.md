# LinkChain — Muse Handover Brief

Updated: 2026-12-06
Repository: https://github.com/xzm1219311/OmniLink
Development branch: `linkchain/stage0-bootstrap`
Original `main`: preserve unchanged; do not force-push, reset, or replace it.

## 1. Mission and scope

Continue the Android proxy client project named LinkChain. The implementation is based on FlClash, not the previous OmniLink Kotlin/Compose + sing-box VPN implementation.

Pinned upstream:
- Repository: https://github.com/concord-net/FlClash
- Tag: `v0.9.5`
- Baseline commit: `deba70d80d2af509171f9c6465de9d14719f0399`

Architecture constraints:
- Flutter/Dart business-layer changes only unless a requirement proves otherwise.
- Do not replace or add a second VPN core.
- Do not modify mihomo core, TUN, VpnService, or low-level transport unnecessarily.
- Keep Gradle namespace `com.follow.clash` because Kotlin sources reference `com.follow.clash.R`.
- Android applicationId is `com.linkchain.app`.
- User needs Android ARM64 APK and has no PC; use GitHub Actions for cloud build/test.
- Keep GPL-3.0, upstream notices, original copyright, and third-party notices.
- Make changes on the development branch only. Do not modify original `main`.
- Update `REPORT_FOR_MUSE.md` with factual status and evidence after each milestone.

## 2. Stage plan

### Stage 0 — Baseline migration
Status: migrated and ARM64 Debug APK successfully built and uploaded by Actions.

Evidence:
- Workflow run: https://github.com/xzm1219311/OmniLink/actions/runs/47653226301
- Conclusion: success.
- Artifact: `LinkChain-stage0-arm64-debug`, 128,458,956 bytes, expires 2026-12-20.
- This is a build artifact, not a device validation. Install and VPN connect/disconnect still need a real Android device test.

Important Android identity detail:
- Keep `namespace = "com.follow.clash"`.
- Keep `applicationId = "com.linkchain.app"`.
- Do not change namespace to `com.linkchain.app`; that previously caused unresolved Kotlin `R` references.

### Stage 1 — Subscription import and reporting
User requirements:
- Native Clash/mihomo YAML.
- Base64 URI lists and plaintext URI lists.
- sing-box JSON outbounds (skip non-node outbounds such as selector/urltest with a count/report).
- SIP008 JSON.
- Protocols to recognize/test: ss, ssr, vmess, vless, trojan, snell, mieru, anytls, hysteria, hysteria2, tuic, wireguard, openvpn, ssh, http, socks5; relevant obfs/v2ray-plugin/shadow-tls plugins; VMess/VLESS ws/grpc/xhttp/reality/vision.
- SSTP exception: detect `sstp://`, report “recognized but unsupported by core” with count; never write it into mihomo config and do not add another core.
- No silent node drops. Explain imported/skipped/unsupported/malformed items.
- HTTPS by default. HTTP plaintext requires a one-time warning and must not be stored for auto-update.
- Clear fetch errors. Parse subscription-userinfo usage/expiry; if absent show unknown.
- Auto update one/all; failed update must preserve prior working config.
- Add fixtures and automated tests.

Changes currently committed:
- SSTP share links are intercepted before core conversion and reported as unsupported, with count, without saving profile/config.
- Widget test added to assert SSTP report and no core decode/config validation.
- SIP008 JSON with a `servers` list is normalized to mihomo `proxies` (Shadowsocks entries) before normal config validation/save.
- Required SIP008 fields are validated; malformed entries throw a user-facing MessageException rather than being silently dropped.
- Plugin mapping includes `obfs-local` to mihomo `obfs` and parses semicolon-separated plugin options.
- Tests added for basic conversion, plugin option mapping, unrelated YAML/JSON pass-through, and malformed SIP008 entries.

Caution / limitations of current SIP008 implementation:
- It is a first pass, not full SIP008 conformance.
- Validate whether port types are numeric, plugin names/options match mihomo schema, and unknown fields should be surfaced.
- It currently handles a SIP008 root object with a `servers` list; do not claim broader formats without tests.
- Verify that the import/save path always routes through `Profile.saveFile` for both downloaded and local imports.
- Add tests for multiple entries, empty list, malformed JSON, invalid port/method/password, plugin-less nodes, and actual mihomo validation.
- Current branch CI run must pass before treating this work as accepted.

Not yet implemented:
- sing-box JSON outbound normalization.
- Full per-item imported/skipped/unsupported report for every URI format.
- HTTP one-time plaintext warning and HTTPS-only auto-update policy.
- Complete protocol/transport fixture matrix.

Implementation note:
- Existing FlClash already delegates share-link decoding to its Go/mihomo converter. Do not duplicate that parser in Dart without a clear need.
- Existing profile update writes to a temporary file and validates before replacing the old profile; preserve this rollback behavior.

### Stage 2 — Proxy selection
Existing upstream code review found:
- Selected proxy mapping is persisted.
- Selection calls core API.
- On failure, optimistic selection is rolled back and an error is surfaced.
- Proxy groups are refreshed.

Still to implement/verify:
- Outermost selector reliably clickable.
- Automatic group selection is first item in the url-test child group.
- Manual selection immediately applies.
- Persist selection across restart.
- Core `now` value is reflected in UI.
- Stale/invalid selection falls back to automatic with explicit notice.
- Widget tests and real device verification.

### Later stages — do not pull into current scope
- Stage 3: true 2–5 hop chain using mihomo-native `dialer-proxy` + url-test, anti-loop/dedup/anti-flap logic and end-to-end chain tests.
- Stage 4: local GeoIP country detection and throughput tests.
- Stage 5: selectable wallpapers/video backgrounds and Android launcher icon switching via activity-alias.
- Stage 6: final acceptance.
Do not start these before stages 0–2 are completed and accepted.

## 3. CI and current run

Workflow file: `.github/workflows/linkchain-ci.yml`

It currently:
1. Checks out recursive submodules.
2. Installs Linux native dependencies.
3. Sets up Java 17, Go 1.27.1, Android NDK r28c, Flutter 3.50.1.
4. Runs `flutter pub get`.
5. Runs `flutter test`.
6. Runs `go test ./...` in `core`.
7. Builds `flutter build apk --debug --target-platform android-arm64`.
8. Uploads `build/app/outputs/flutter-apk/app-debug.apk` as an Actions artifact.

Latest run at handover:
- https://github.com/xzm1219311/OmniLink/actions/runs/47654626379
- Run ID: `47654626379`
- Commit: `d6d9dd93965bf574ad23d55c76b178bbec5ee513`
- At last check: Flutter tests were in progress; Go tests, APK build and artifact upload had not started.
- Do not call it green until the run conclusion is success and the artifact is present.

Earlier cancelled/failed CI runs are superseded by the latest run; do not mistake cancellation caused by subsequent pushes for code test failure. Stage 0 dedicated build run above is independently green.

## 4. Recent commits (newest first)

- `c039053f79d6464b8ce2d0b4aa343a67d5f8379a` — Document SSTP reporting and SIP008 import support
- `d6d9dd93965bf574ad23d55c76b178bbec5ee513` — Add SIP008 normalization tests
- `5d6d894c9938a6335acb02962ae2d7b3b01674f7` — Normalize SIP008 JSON subscriptions into mihomo proxies
- `9c038f63ea9c73e9c8500c7428794e60d2ce2ec8` — Record successful Stage 0 ARM64 APK build
- `a1be83d4eb180d03a8faba41444019734c2a590a` — Add LinkChain implementation status report
- `7cdcc89daa723c83b8d480ebf1a0b5202c4c5b7a` — Test explicit SSTP unsupported import report
- `ab275193edeaf4454683eb7c59eab446ca6e59b9` — Report unsupported SSTP share links before import

## 5. Immediate next actions for Muse

1. Check latest Actions run `47654626379`; inspect Flutter test failure details if it fails. Fix actual failures and rerun.
2. If Flutter tests pass, confirm Go tests, ARM64 build, and artifact upload complete successfully.
3. Review SIP008 normalizer for schema correctness and add edge-case fixtures; do not overclaim full compatibility.
4. Implement sing-box JSON normalization carefully:
   - Parse `outbounds`.
   - Convert only supported node outbound types into mihomo proxies.
   - Skip selector/urltest and other group/non-node outbounds with explicit counters/reasons.
   - Preserve tags as names and relevant transport/TLS/plugin fields.
   - Reject unsupported types visibly; never silently drop.
   - Validate converted config with existing mihomo config validator.
5. Add URI import report with counts and per-item reason while reusing core converter.
6. Implement one-time HTTP warning and ensure insecure HTTP subscriptions are not retained for automatic updates.
7. Then audit/test Stage 2 selector UI and core `now` synchronization.
8. Update `REPORT_FOR_MUSE.md` and this handover document with commit IDs and actual CI evidence.

## 6. Working rules

- Do not claim a feature is complete just because code was added; require tests and CI.
- Do not claim device VPN works based only on successful compilation.
- Never overwrite `main`.
- Keep each meaningful change in a separate commit.
- Do not remove upstream attribution or license files.
- User is on ChatGPT Free and uses a phone; minimize requests for manual terminal/code operations.
- ChatGPT conversation itself cannot remain running indefinitely. GitHub Actions runs independently in the cloud but only executes configured deterministic workflows; it is not an autonomous AI engineer.
