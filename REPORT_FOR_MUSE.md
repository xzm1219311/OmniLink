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
2. One failure in `test/lint/internal_marks_test.dart`: upstream keeps `core/Clash.Meta` and `plugins/prism_ui` as git submodules, so `git ls-files` never descends into them; this repository vendors both trees as tracked files, and the lint flagged mihomo's own fixture proxy names in `core/Clash.Meta/adapter/outboundgroup/patch_test.go`.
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

- Per-item URI import report (commits `3d47f03e089a`, `81f8f4c9dc1c`, `5d0377b92d91`, `42bffb32cead`): URI-list and base64 subscription content is accounted line by line, reusing the core share-link converter (no second URI parser in Dart). The report names the imported count with a per-protocol breakdown, every skipped line with its reason, and link types the bundled core cannot convert (SSTP) by name. Share-link imports surface the report in a dialog after the import completes (surfacing it from inside the import task deadlocks against the task's own loading UI); subscription imports whose content turns out to be a URI list are accounted inside core validation, and the summary is only kept when its total agrees with the number of proxies the core actually converted. A batch import now succeeds partially: readable links import, unreadable ones are reported. Pure-SSTP batches keep the original explicit unsupported message.
  - Tests: unit tests for the accounting helpers (mixed readable/unreadable lines, SSTP, schemeless lines, empty results); controller tests for the validation-fallback accounting, including the disagreement guard; widget tests for partial batch imports with the report dialog, an SSTP batch, and an all-unreadable batch.
  - Verification: run `47684531538` (commit `3de81526a511`) **success** — full suite green. Getting there required fixing the batch widget tests themselves: awaiting real file IO inside the fake-async test zone deadlocks, so the tests now alternate real-async waits with pumps, and let the loading hide timer elapse before the test ends.
- HTTP one-time import warning (commit `09f88d5c78ef`): importing an `http://` subscription URL asks once, in a dialog, before anything is fetched. Accepting imports that one time only: the saved profile is stored as a file profile with an empty URL and auto-update off, so it cannot enter either update sweep; a batch import warns once for the whole batch, and declining skips only the HTTP entries. As defense in depth, the automatic update sweep also skips any stored URL profile whose URL is plain HTTP. HTTPS behavior is unchanged.
  - Tests: widget tests against a real loopback HTTP server (the widget-test binding stubs every HttpClient with a 400 response, so the group hands HttpClient creation back to dart:io): decline imports nothing and never touches the server; accept imports once and stores a file profile with no URL; HTTPS shows no warning; batch decline/accept behavior.
  - Verification: the HTTP tests pass from run `47692789272` on; the full tree including them is green at run `47697046416`.
- Protocol/transport fixture matrix (commits `4cc2e2684f54`, `6ec2858ee5c8`, `db9b14d5f26e`): Dart fixtures extend the sing-box and SIP008 conversion coverage (shadowsocks with obfs, v2ray-plugin and shadow-tls plugins; vmess over websocket and gRPC; tuic; anytls; hysteria v1; ssh; HTTP). Two converter fixes came out of the fixtures: a bare flag in plugin options (the v2ray-plugin `tls` switch) now becomes a boolean in both the SIP008 and sing-box parsers, matching what mihomo expects, and sing-box anytls idle-session options now map to their mihomo names. Go fixtures in `core/linkchain_fixtures_test.go` decode real-form share links for ss (both plugins), vmess (JSON and query forms), vless (reality with vision flow, xhttp), trojan, hysteria2, tuic, ssr, mieru and anytls through the bundled core converter and validate every converted proxy with the core parser; a native config fixture covers snell, ssh, mieru, ssr, wireguard and plugin-carrying shadowsocks; an OpenVPN fixture with real (throwaway) PEM material validates through the per-proxy parser.
  - Verification: run `47697046416` (commit `4cc2e2684f54`) **success** for the Dart side; run `47702082320` (commit `db9b14d5f26e`) **success** for the Go side (the first Go run failed only because the embedded OpenVPN PEM constants were malformed; they were regenerated).
  - Known core limitation found by the fixtures: the bundled share-link converter only maps the obfs and v2ray-plugin shadowsocks plugins; a shadow-tls plugin in an `ss://` link is silently dropped (the node imports without the plugin). The vendored core is not patched for this.

### Stage 1 status

- Stage 1 is complete: every item above is implemented and covered by tests that pass in CI. The final full green run for the stage is `47702082320` (commit `db9b14d5f26e`).
- No device-level validation of any import path has been performed; all evidence is CI build/test evidence.

## Stage 2 — Proxy selection

### Audit of the upstream behavior (read from the branch code)

- Group kinds: Selector groups take a direct pick; URLTest and Fallback groups are computed-selected (the core picks the fastest / first alive member); LoadBalance and Relay groups cannot be selected at all (the UI shows a not-selectable notice).
- Tapping a node in a computed group pins it: the core honors the pin while that node is alive and falls back to automatic choice when it dies. Tapping the pinned node again clears the pin, back to automatic. There is no explicit automatic entry in the list; the toggle gesture plays that role.
- Selection flow: a tap updates the persisted selection map optimistically, then calls the core; a core error rolls the map back and shows an error. Existing tests cover this success/rollback/debounce behavior.
- Persistence: the selection map is stored in the profile record, and every core setup reapplies it to the matching core groups, so picks survive restarts and config rebuilds.
- Display: for computed groups the UI shows the core-reported current node; for Selector groups it shows the persisted pick when that node is still a member, otherwise the core-reported current node.
- Gaps against the LinkChain requirements: a pick whose node was renamed or removed by a subscription update was never cleaned up and never reported (display and core degraded silently); persistence is keyed by node name only, so a provider renaming its nodes lost every pick.

### Design decision

The literal wrapper-group rewrite (wrapping every user-facing group in a generated Selector whose first member is a generated URLTest subgroup) was not built: it would rewrite user configs and break rule targets and provider references. The upstream mechanism is semantically equivalent — automatic by default, a manual pin honored while the node is alive, automatic fallback when it dies — and the core selection API is name-based, so stored selections stay name-based for compatibility with the core setup path. The genuine gaps above were filled instead.

### LinkChain changes made

- Selection reconciliation (commits `0e93bc5c65a9`, `0973fe371ed9`, `336c82314ce5`): pure functions in the profile model compute, from the pre- and post-update configs, a reconciled selection map. A pick survives when its node is still a group member; when the node was renamed but an endpoint-identical node (type, server, port, credential) is a member, the pick follows it to the new name; when the node or the group is gone, the pick is dropped so the group returns to automatic selection. Provider-fed groups and built-in groups are left untouched, and without both configs nothing changes.
- `ProfilesAction.updateProfile` snapshots the old config before the download (only for profiles that carry selections) and reconciles right after the refreshed profile is stored, before the core is re-applied. User-initiated updates that drop picks raise a one-time warning banner saying the affected groups fell back to automatic selection; automatic updates reconcile silently.
- Tests: unit tests for endpoint identity and every reconciliation rule (keep, rename-follow, no remap outside the group, vanished node, vanished group, provider-fed group, built-in group, nested-group pick, missing configs, empty pick); action tests for the persisted remap and drop; a widget test for the fallback notice. Point-selection behavior itself is covered by the upstream selection tests cited in the audit.
- Verification: run `47707346614` (commit `eddc7bc4175f`) **success** for the pure functions; run `47712222552` (commit `336c82314ce5`) **success** for the wiring (Flutter tests, Go core tests, ARM64 build, artifact upload). Artifact: `LinkChain-arm64-debug` (128,502,973 bytes, expires 2026-12-20).

### Not yet implemented / verified

- Reconciliation runs on the subscription-update path; editing a profile's file directly in the profile editor does not reconcile its selections.
- No device-level validation of selection behavior has been performed.

## CI

- `.github/workflows/linkchain-ci.yml` runs Flutter tests, Go core tests, builds the Android ARM64 Debug APK, and uploads the APK as artifact `LinkChain-arm64-debug` (14-day retention). It runs on pushes to `linkchain/stage0-bootstrap` that touch source, test, or workflow paths, and on manual dispatch. Concurrency is set to cancel in-progress runs, so intermediate runs cancelled by a subsequent push are expected and are not failures.
- Latest full green run: `47712222552` at commit `336c82314ce5` (see Stage 2 verification above).
- Two upstream tests are intermittently flaky and unrelated to the LinkChain changes: the code_forge caret scroll widget test, and the clash provider download-race tests in `test/providers/clash_providers_action_test.dart` (a cache file deletion races the very download under test). Each has both passed and failed on identical trees; single occurrences are re-run rather than treated as regressions.
- No device VPN validation has been performed at any stage so far; CI success is build/test evidence only.
- Detailed handover instructions, architecture constraints, requirements, evidence, and next actions are in `HANDOVER_TO_MUSE.md`.

## Next work

1. Stage 3: chain proxy (dialer-proxy chains with per-hop automatic best-relay selection and manual lock).
2. Stage 4: GeoIP country display and real throughput in speed tests.
3. Stage 5: changeable app icon and wallpaper (including video wallpaper).
4. Stage 6: final full acceptance on a real device by the user (no device validation has been performed at any stage so far).
