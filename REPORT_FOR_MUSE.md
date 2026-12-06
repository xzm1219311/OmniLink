# LinkChain implementation report

Branch: `linkchain/stage0-bootstrap`

## Stage 0 — FlClash baseline migration

- Pinned upstream: `concord-net/FlClash`, tag `v0.9.5`, commit `deba70d80d2af509171f9c6465de9d14719f0399`.
- Android Gradle namespace remains `com.follow.clash` to preserve Kotlin `R` references; applicationId is `com.linkchain.app`.
- Display strings are changed to LinkChain.
- Original `main` branch is not the development target.
- Verification: GitHub Actions run `47653226301` completed successfully, including ARM64 Debug APK build and artifact upload. Artifact: `LinkChain-stage0-arm64-debug` (128,458,956 bytes, expires 2026-12-20). No device VPN validation has been performed.

## CI baseline repair (2026-12-06, Muse)

The first full test-and-build run `47654626379` (commit `d6d9dd93965b`) failed in the Flutter test step: 5,461 passed, 12 failed, 9 skipped. Root causes found in the job log and fixed:

1. Ten failures in `test/tool/release_contract_test.dart`, `test/tool/publish_test.dart` and `test/tool/flutter_pin_test.dart` were all `PathNotFoundException` for upstream files the Stage 0 migration had dropped: `.github/workflows/build.yaml`, `.github/release_template.md`, `.github/homebrew_cask_template.rb`.
   - Fix commit `9ac3f469a2f6`: restored the two templates verbatim from `concord-net/FlClash` v0.9.5 and the workflow with its branch-push triggers replaced by manual dispatch only, so it cannot compete with `linkchain-ci.yml` on branch pushes.
2. One failure in `test/lint/internal_marks_test.dart`: upstream keeps `core/Clash.Meta` and `plugins/prism_ui` as git submodules, so `git ls-files` never descends into them; this repository vendors both trees as tracked files, and the lint flagged mihomo's own fixture names (`p1-hk`, `p2-us`, ...) in `core/Clash.Meta/adapter/outboundgroup/patch_test.go`.
   - Fix commit `ae9e2751f19a`: the lint now skips the two vendored submodule trees, mirroring upstream semantics. It still covers every project-owned file.
3. One failure was GPT's own Stage 1 test: `addProfileFromLink with a share link reports SSTP as recognized but unsupported` timed out after 10 minutes. Root cause: `shareLinkSchemes` in `lib/common/constant.dart` did not contain `sstp`, so an `sstp://` link was treated as a subscription URL and a network download was attempted instead of reaching the SSTP interception in `_fromShareLinks`.
   - Fix commit `e24772e9a470`: added `sstp` to `shareLinkSchemes`. This only changes routing; `_fromShareLinks` intercepts the link before any core conversion and reports it as recognized but unsupported.

Verification after the fixes:

- Run `47656592814` (commit `e24772e9a470`): 5,472 passed, 1 failed, 9 skipped. The single failure was `test/plugins/code_forge/caret_scroll_test.dart` (scroll extent expectation), a widget test in the vendored code_forge plugin unrelated to these changes; the same test passed in run `47654626379`.
- Re-run `47658192150` of the same commit via workflow_dispatch: **success**. Flutter tests, Go core tests, ARM64 Debug APK build and artifact upload all succeeded. Artifact: `LinkChain-arm64-debug` (128,460,000 bytes, expires 2026-12-20).

## Stage 1 — Subscription import

### Existing upstream capabilities confirmed by code review

- URL and file profile import, share-link import, profile auto-update.
- Subscription usage/expiry parsing from `subscription-userinfo`.
- Profile update writes a temporary file and validates before replacing the existing profile.
- Go share-link conversion is delegated to mihomo's `convert.ConvertsV2Ray`.
- All import paths (URL update, file import, custom import) route through `Profile.saveFile`, which validates via the core before replacing the saved file; both normalizers below hook into that single point.

### LinkChain changes made

- SSTP share links are detected before mihomo conversion and produce an explicit message: recognized but unsupported by the bundled core, counted, and not written to the profile. Widget test asserts the message and that no profile/config is saved. (Routing fix `e24772e9a470` above was required for this to work from `addProfileFromLink`.)
- SIP008 JSON normalization into mihomo Shadowsocks proxy definitions during profile file save/import (commit `5d6d894c9938`), hardened by commit `401631cdf43c` after review:
  - `server_port` is coerced from int/num/numeric string to int and range-checked (1–65535); invalid ports fail with an explicit per-entry error instead of an opaque core validation failure.
  - `obfs-local` plugin options are mapped to mihomo's schema: `obfs=` → `mode`, `obfs-host=` → `host` (the first pass kept `obfs-host`, which mihomo does not use).
  - Duplicate node names are disambiguated with a numeric suffix instead of failing core validation.
  - Tests cover: basic conversion, plugin option mapping, multiple entries, plugin-less nodes, empty server list, invalid JSON pass-through, string/invalid ports, missing method/password, duplicate remarks, ordinary YAML/unrelated JSON pass-through.
  - Verification: run `47660855030` (commit `401631cdf43c`) **success** — Flutter tests, Go core tests, ARM64 build, artifact upload all passed. Artifact: `LinkChain-arm64-debug` (128,465,316 bytes, expires 2026-12-20).
- sing-box JSON normalization (commit `a8acb1eeffe0`): `Profile.saveFile` chains `normalizeSingBoxSubscription` after the SIP008 normalizer. Documents with a top-level `outbounds` list are converted to mihomo proxies:
  - Converted node types: shadowsocks (with the same plugin mapping), vmess, vless (flow, packet-encoding, ws/grpc/http/httpupgrade transports, TLS with utls fingerprint and reality-opts), trojan, anytls, hysteria, hysteria2 (salamander obfs, bandwidth as `N Mbps` strings), tuic, wireguard (single peer flattened into server/port/public-key; multi-peer kept as a peers list; `local_address` split into `ip`/`ipv6`), socks (as socks5; SOCKS4 reported unsupported), http, ssh.
  - Structural outbounds (`selector`, `urltest`, `direct`, `dns`, `block`) are skipped and counted in the conversion result (`convertSingBoxOutbounds` returns proxies + skipped + unsupported for testability).
  - Unsupported node types (for example `shadowtls`) and malformed entries are reported by name with reasons and abort the import with a `MessageException`; nothing is silently dropped. Empty `outbounds` and documents containing only structural outbounds also fail with explicit messages. Non sing-box documents pass through untouched.
  - sing-box `detour` references are resolved through the tag→name map into mihomo `dialer-proxy`.
  - Tests cover: mixed node+group documents with skip counts, transport/TLS/reality mapping, hysteria2 obfs/bandwidth, wireguard flattening, detour mapping, unsupported type reporting, empty outbounds, missing credentials, pass-through of non sing-box documents.
  - Verification: run `47663253941` (commit `a8acb1eeffe0`) **success** — Flutter tests, Go core tests, ARM64 build, artifact upload all passed. Artifact: `LinkChain-arm64-debug` (128,487,010 bytes, expires 2026-12-20).

### Not yet implemented / verified

- Full per-item import report UI for all unsupported/malformed URI types (converters currently surface a single explicit error message per import; the structured per-type counts exist only inside the sing-box conversion result used by tests).
- HTTP plaintext one-time warning and HTTPS-only automatic subscription update policy.
- Broader protocol/transport fixture matrix against the actual core validator in CI (normalizer outputs are unit-tested; end-to-end core validation happens in `Profile.saveFile` on device, which CI does not exercise with sing-box/SIP008 fixtures).
- No device-level validation of any import path has been performed.

## Stage 2 — Proxy selection

### Existing upstream capabilities confirmed by code review

- Selected proxy mapping is persisted in the profile.
- Proxy changes call the core API; failures roll back the optimistic selection and surface an error.
- Proxy groups are refreshed after selection.

### Not yet implemented / verified

- Explicit UI interaction test for the outermost selector.
- Automatic group ordering/selection behavior requested for LinkChain (select wrapper with the url-test child as the first, automatic, entry).
- Core `now` synchronization and stale-selection fallback behavior.
- Device-level manual switching validation.

## CI

- `.github/workflows/linkchain-ci.yml` runs Flutter tests, Go core tests, builds the Android ARM64 Debug APK, and uploads the APK as artifact `LinkChain-arm64-debug` (14-day retention). It runs on pushes to `linkchain/stage0-bootstrap` that touch source, test, or workflow paths, and on manual dispatch. Concurrency is set to cancel in-progress runs, so intermediate runs cancelled by a subsequent push are expected and are not failures.
- Latest full green run: `47663253941` at commit `a8acb1eeffe0` (see Stage 1 verification above).
- No device VPN validation has been performed at any stage so far; CI success is build/test evidence only.
- Detailed handover instructions, architecture constraints, requirements, evidence, and next actions are in `HANDOVER_TO_MUSE.md`.

## Next work

1. URI import report with per-item counts and reasons, reusing the core converter (Stage 1 remainder).
2. HTTP one-time plaintext warning; ensure insecure HTTP subscriptions are not retained for automatic updates (Stage 1 remainder).
3. Stage 2 selector behavior: select-wrapper groups with automatic first entry, selection persistence across subscription updates, core `now` reflection, stale-selection fallback with notice, plus widget tests.
4. Re-run full CI and update this report with actual results.
