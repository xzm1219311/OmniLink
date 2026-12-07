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

## Stage 3 — Chain proxy (dialer-proxy)

### Design decision

A chain is materialized as a **generated standalone file profile** instead of being injected into the user's subscription profile. Enabling a chain builds a self-contained config (hop node clones with `dialer-proxy` wiring, per-hop select wrappers, one `CHAIN-OUT` select group, a single `MATCH,CHAIN-OUT` rule), stores it as a file profile named `链式 · <name>`, and switches the current profile to it. The user's own subscriptions are never rewritten; disabling a chain is just switching back to the original profile. Selections made on the generated profile (manual pins per hop) are reconciled across regenerations with the stage-2 endpoint-identity machinery. Chain definitions persist as JSON in SharedPreferences (`linkchain.chains.v1`), independent of any profile.

### LinkChain changes made

- Pure chain model (`lib/models/chain.dart`, commit `5f626ef0b977`): `ChainDefinition`/`ChainHop` with four pool kinds (whole source profile, one group of it, hand-picked nodes, nodes of one country); `buildChainConfig` generates 2–5 hop configs — each hop gets a select wrapper `HOP{n}` whose first member is the `HOP{n}-AUTO` url-test subgroup (automatic best node by default, manual pin honored via the wrapper), node clones named `<name> ⟵链` whose `dialer-proxy` points at the previous hop's wrapper, and anti-flap pacing that escalates per hop (180s/100ms, 300s/200ms, then 600s/300ms). Loop safety: a node endpoint (type|server|port|credential) may appear in at most one hop — later duplicates are skipped with a warning, and an emptied hop fails the build loudly rather than producing a broken chain. Nothing is dropped silently: every skip lands in `ChainBuildResult.warnings`.
- Go core validation fixtures (`core/linkchain_chain_test.go`, commit `ea848d1982d8`): 2-, 3- and 5-hop documents mirroring the Dart generator output are validated through `handleValidateConfig`, so the vendored mihomo parser itself accepts the generated chain shape (clones, dialer-proxy chains, wrapper groups).
- Chain management page (`lib/views/chains.dart`, commit `ab0e73d87c4e`): list of chain definitions with per-hop **current node display** (resolved from the live core groups: wrapper pin → auto subgroup's current pick, shown as 自动 · <node> or 已锁定 · <node>), enable (materialize + switch profile), regenerate, delete, and an end-to-end 测速 that runs the core delay test against `CHAIN-OUT`. The editor configures each hop's source profile, pool kind, group / hand-picked nodes / country, and saves on every change. Entry point: 工具 → 设置 → 链式代理.
- Tests: Dart unit tests cover pool resolution for all four kinds, config generation (dialer wiring, pacing, dedupe warnings, empty-hop failure, hop-count bounds), current-node resolution, and definition persistence round-trip; Go fixtures cover core acceptance.

### Verification

- Run `47720421241` (commit `5f626ef0b977`, workflow dispatch re-run after the known caret-scroll flake failed run `47718607151`) **success**.
- Run `47723250777` (commit `ea848d1982d8`) **success** — Go chain fixtures validated by the core.
- Run `47728115890` (commit `ab0e73d87c4e`, workflow dispatch re-run after the same flake failed run `47726272227`) **success** — Flutter tests, Go core tests, ARM64 build, artifact upload all green.

### Not yet implemented / verified

- Regenerating a chain after its source subscription updates is a manual action on the chain page; chains do not auto-regenerate on subscription updates (pins are reconciled when regeneration happens).
- Pools are drawn from a profile's inline proxies and static groups; nodes that only arrive through a proxy-provider cannot be chain pool members.
- Country pools currently match on the country signal in node names (flag emoji / country names); stage 4 adds offline GeoIP for IP-literal nodes.
- The chain page's 测速 measures end-to-end delay; real download throughput arrives in stage 4.
- No device-level validation of chain traffic has been performed.

## Stage 4 — Country display and throughput

### LinkChain changes made

- Offline country resolution (`lib/common/country.dart`, commit `6f31087c717f`): three signals, all offline — the flag emoji in a node name, English/Chinese country-name fragments and standalone ISO tokens in the name, and a bundled GeoIP database for IP-literal servers. The database (`assets/data/linkchain_geoip.bin`, 3,330,189 bytes, 331,476 ranges) is generated from the same MetaCubeX geoip.metadb the app already ships, re-encoded into a compact binary-search format (magic `LCIP`, sorted non-overlapping IPv4 ranges with ISO alpha-2 codes); it loads from the asset bundle, never from the network.
- Country display: proxy cards append `· <flag> <Chinese country name>` to the node type line (both card layouts), resolved from the node name; the chain editor's node picker and country pools use the full resolver (name first, then GeoIP for IP-literal nodes).
- Real download throughput (`lib/models/throughput.dart`, same commit): `measureDownloadThroughput` downloads a test payload (Cloudflare speed endpoint, 10 MB) through the running core's mixed port, so the bytes travel the actual egress path; `summarizeThroughput` turns cumulative samples into a sustained rate (MB/s and Mbps), excluding the connection-setup baseline. The chain page's 整链测速 now reports end-to-end delay **and** whole-chain throughput (`整链延迟：X ms · 吞吐：Y MB/s`).
- Tests: unit tests for name resolution (flag, EN/CN names, Indonesia-vs-India precedence, ISO tokens), the LCIP parser and binary-search lookups (edges, misses, truncated data), the name-vs-GeoIP precedence in `countryCodeForProxy`, throughput summarization (baseline exclusion, degenerate inputs) and the injected-stream measurement path.

### Verification

- Run `47730861078` (commit `6f31087c717f`) failed only the dead-file lint: `throughput.dart` was not yet referenced — the wiring landed in the next commit.
- Run `47732314811` (commit `5f712eaac5c4`) failed on a compile error in the chain editor's country map (a `case` pattern combined with `&&`); fixed in commit `61cbfeac0b8c` by a plain loop plus naming the `ThroughputResult` type at the call site.
- Run `47734107824` (commit `61cbfeac0b8c`) **success** — Flutter tests, Go core tests, ARM64 build, artifact upload all green.

### Not yet implemented / verified

- Proxy cards resolve country from the node **name** only: the runtime proxy objects do not carry server addresses, so GeoIP applies where definitions are available (chain pools and the node picker), not on the cards. IP-literal nodes with uninformative names show no country on the card.
- Throughput measures the live egress path through the mixed port; it is exposed on the chain page (where the chain is the egress once enabled). There is no per-node throughput button, because a single node's throughput cannot be measured without routing traffic through it.
- The GeoIP snapshot is static (built 2026-12-07 from MetaCubeX data); it updates only when the bundled asset is regenerated.
- No device-level validation of country labels or throughput numbers has been performed.

## Stage 5 — Launcher icon and wallpaper

### LinkChain changes made

- Preset launcher icons (commit `537426e1ab84`): the manifest's `MAIN`/`LAUNCHER` intent filter moved from `MainActivity` to seven `activity-alias` entries — `IconDefault` (stock artwork, enabled) plus six generated chain-link colorways (blue, emerald, violet, sunset, graphite, rose), each with legacy mipmap PNGs in five densities and an adaptive icon (background color + foreground PNG). `AppPlugin` gained a `setLauncherIcon` channel method that enables exactly one alias and disables the rest via `PackageManager.setComponentEnabledSetting` (`DONT_KILL_APP`). The settings page （工具 → 设置 → 应用图标） lists the presets with color swatches and tracks the active one.
- Custom image, stated honestly: Android does not let an app replace its own launcher icon with a user image. The icon page says so in plain text and offers the supported equivalent — pick an image, it is copied into app-private storage, and `pinCustomShortcut` asks the launcher to pin a shortcut with that image (`ShortcutManagerCompat.requestPinShortcut`, bitmap icon, the app's launch intent). The original icon remains, which the page also states.
- Wallpaper system (same commit): `lib/models/wallpaper.dart` holds the library/settings model (entries, enable flag, rotation policy — manual / every app start / hourly / daily — sequential or shuffle order, dim-overlay opacity, cover/contain fit) persisted as JSON in SharedPreferences, with a pure `resolveWallpaperIndex` decision function. Files are copied into `<app home>/linkchain/wallpapers/` in private storage. `lib/views/wallpaper.dart` provides the background layer (mounted behind the home shell's pages; the shell surface turns transparent while a wallpaper is active), the management page （工具 → 设置 → 壁纸）, and `WallpaperFullView`, an unobstructed full-screen viewer (swipe between entries, tap toggles the controls). Video wallpapers use `video_player` (added to pubspec): muted, looping, and paused whenever the app leaves the foreground via a lifecycle observer.
- Tests: model tests for the JSON round-trip and every rotation rule (manual stays, onStart advances once, hourly/daily thresholds, wrap-around, shuffle never repeats the current entry, unknown active id fallback).

### Verification

- Run `47736703233` (commit `537426e1ab84`) failed on three compile/lint issues (a `const` GlyphIcon with parameters, `BoxDecoration` borderRadius banned by the superellipse lint, and the file_picker 13 API change); fixed in commits `a5fdcbd6c617` (glyph swatch, non-const Scaffold, picker API) and `d538ff7ff2d4` (icons import, const removal in the viewer).
- Run `47739993586` (commit `d538ff7ff2d4`) **success** — Flutter tests, Go core tests, ARM64 build, artifact upload all green. Artifact: `LinkChain-arm64-debug` (134,151,557 bytes, expires 2026-12-21).

### Not yet implemented / verified

- Icon switching and pinned shortcuts depend on the device launcher honoring them; some launchers refresh slowly or refuse pinned shortcuts. Not validated on a device.
- The wallpaper shows behind pages that use the shell's page surface; pages or dialogs that paint their own opaque background cover it. The full-screen viewer is always unobstructed.
- Video pause is tied to the app lifecycle (backgrounded = paused); a video keeps playing while a pushed in-app page covers the background.
- The management pages use tap-to-toggle list rows for switches (matching this app's settings patterns) rather than switch widgets.
- No device-level validation of icons or wallpapers has been performed.

## Round 4 — Acceptance fixes and rebrand （星涟 / StarRipple)

The user's first real-device acceptance (2026-12-07) passed the main functions but reported: a set wallpaper was invisible (it flashed once on the profiles page, then vanished), the app name and icon were not to their liking, and the UI was all-white and barely distinguishable from stock FlClash. This round fixes those five points. The app is now **星涟 (StarRipple)**; the applicationId is unchanged (`com.linkchain.app`), so the new APK overlay-installs over the stage-5 build with data intact.

### 1. Wallpaper invisible — root cause and fix

- **Root cause.** The stage-5 background layer itself worked: the home shell mounted `WallpaperBackground` behind its pages and turned its own surface transparent while a wallpaper was active. But every page then painted its **own opaque scaffold background** over it — the app `Scaffold` (lib/ui) hands its background to prism's `_ScaffoldFrame`, which fills the whole page with `scaffoldBackgroundColor` (or an explicit color, as the dashboard passes). The wallpaper only showed for the frames before a page's own frame painted — exactly the "flash, then gone" the user saw, worst on pages like profiles whose content is mostly bare surface.
- **Fix** (commit `083880c102232`). A new inherited scope, `WallpaperPageScope` (lib/ui/scaffold/scaffold.dart), carries "a wallpaper is active" down to every page's `Scaffold`. `ThemeManager` provides it above the navigator (tab pages and pushed pages alike) and rebuilds it from `WallpaperController` notifications. A page-form `Scaffold` with no explicit background then paints the page surface at 55% opacity (`wallpaperPageBackgroundAlpha`), bar included, so the wallpaper reads as the background on the dashboard, profiles, proxies, tools and every pushed page; the existing user-adjustable dim overlay still applies on the wallpaper itself for readability. The dashboard, which names its own page color, applies the same translucent color explicitly. Sheets and dialogs keep their opaque surface (the scope is only read by the page form), and with no wallpaper active every page is byte-identical to before.
- **Tests** (commits `6e18fbc77c12`, `0a5d2a92b18d`, `5194c70a1ad`): `test/widgets/wallpaper_background_test.dart` asserts a page scaffold paints the translucent wallpaper surface while the scope is active, keeps its default (null) background without one, and that `WallpaperBackground` renders the active entry's media. (Two authoring lessons from the red runs: `WallpaperEntry.isVideo` is a required parameter, and real file IO inside a `testWidgets` body deadlocks in the fake-async zone — the temp image is created inside `tester.runAsync`.)

### 2. Rename to 星涟 (commit `56114942409b`)

- Android `app_name` → 星涟， `service_channel_name` → 星涟服务 (drives the launcher label and the VPN/notification surfaces).
- Dart gains `appDisplayName = '星涟'` (lib/common/constant.dart) for display surfaces: the app window title, the about page (which also shows the Cyrene artwork as its logo and a "StarRipple" caption), and the pinned-shortcut label. The existing `appName` constant deliberately stays `'FlClash'`: it also feeds plumbing such as the subscription-download User-Agent, which servers match on, so renaming it could change what subscription servers return. Package id, repo name and code identifiers are untouched.

### 3. Cyrene launcher icon (commits `530c64717955`, `ee1ec68a2769`)

- New `IconCyrene` activity-alias from the supplied portrait: legacy PNGs in five densities (full-bleed), and an adaptive icon whose foreground keeps the artwork at ~85% scale centered on the canvas (the face sits near the artwork's center, well inside the adaptive safe zone) over a soft lavender background (`#DCCBF5`, sampled from the artwork). `IconCyrene` is the manifest's default-enabled alias and `IconDefault` now starts disabled, so an overlay install switches the desktop icon to Cyrene immediately. The seven stage-5 presets remain switchable in 工具 → 设置 → 应用图标， where Cyrene now lists first with an artwork thumbnail instead of a glyph swatch.
- **Upgrade trap, handled.** Android persists explicit alias enabled-states across upgrades: a user who had picked an icon in stage 5 has explicit states for all seven old aliases, and the newly added `IconCyrene` (default-enabled) could have ended up enabled alongside their pick — two launcher icons. A one-time migration in `AndroidManager` (flag `linkchain.launcherIconMigrated.v2`) re-applies the stored preset when one exists (disabling every other alias, Cyrene included) or applies Cyrene when none does, and records the choice as the current preset. Users who never touched the switcher simply get the new manifest default.

### 4. Built-in Cyrene wallpaper (commit `ee1ec68a2769`)

- The official artwork ships as `assets/images/cyrene_wallpaper.jpg`. The wallpaper management page leads with a prominent 内置壁纸 · 昔涟 entry (artwork thumbnail, "点按设为壁纸"); one tap copies the asset into the private wallpaper library under the stable id `builtin-cyrene` and activates it through the pure `activateWallpaperEntry` helper (lib/models/wallpaper.dart; unit-tested for add/activate and duplicate-free re-apply). It is **not** enabled by default — nothing changes until the user taps. Once set it behaves like any library entry (full-screen view, rotation, deletion).

### 5. Visual differentiation (commits `0b598a832552`, `e8cf35e39518`)

- **Default theme seed**: `defaultPrimaryColor` changes from the stock iOS blue `0xFF007AFF` to a pink-purple matched to the artwork, `0xFFB388D9`. Seeded Material schemes tint their surfaces from the seed, so pages, cards and grouped surfaces pick up the hue in light and dark modes instead of the blue-white FlClash look. Two constraints shaped the change: `defaultPrimaryColors` keeps its original order (the website-palette test pins the first seven seeds) with the brand color appended as a selectable swatch; and existing installs had the old blue **stored** as their primary color (it was the default in `defaultThemeProps`), so a one-time Android migration (flag `linkchain.themeColorMigrated.v2`) rewrites exactly `0xFF007AFF` to the new default — a deliberate pick of any other color is untouched, and fresh installs get the new default from the constant directly.
- **Brand strip**: the dashboard top now shows the Cyrene artwork + 星涟 / StarRipple on the scrolling layouts (phone, tablet, two-column desktop). The wide desktop grid is height-fitted to the window under exact geometry tests; it deliberately keeps its original rows (it still gets the name, icon and reskin).

### Verification

- Run `47767138992` (commit `083880c102232`) **success** — wallpaper scope fix.
- Runs `47770825753` / `47772848228` failed on the new widget test (compile error, then the fake-async IO deadlock described above; the second also hit the known clash-providers flake). Fixed in `0a5d2a92b18d` / `5194c70a1ad`; run `47776165829` **success**.
- Run `47779328063` (rename) failed the about-view tests because they render the about page, whose new logo asset had not landed yet; the icon-resources commit `530c64717955` brought the assets, and run `47781800055` is **success**. (That run also had a single one-off failure in `read_apart_test.dart`, unrelated to these changes; it passed in the runs before and after.)
- Run `47784986488` (commit `ee1ec68a2769`) **success** — icon wiring, migrations, built-in wallpaper.
- Run `47788822451` (first reskin commit `0b598a832552`) failed 13 tests: the wide-desktop geometry/table tests (brand strip in the fitted grid), the theme default-color test, and the website-palette test — all addressed in `e8cf35e39518` as described above.
- Run `47792211636` (commit `e8cf35e39518`): attempt 1 failed **only** the known code_forge caret-scroll flake; attempt 2 (re-run of the same commit) **success** — Flutter tests, Go core tests, ARM64 build, artifact upload all green. Artifact: `LinkChain-arm64-debug` (135,200,115 bytes, expires 2026-12-21).

### Not yet implemented / verified

- No device-level validation of this round (per the standing arrangement the user re-runs acceptance on the final APK): wallpaper visibility on real pages, the icon actually switching on the user's launcher after overlay install, and both one-time migrations firing on their stored state are CI-verified only in logic, not observed on a device.
- Sheets and dialogs still paint opaque surfaces over the wallpaper (by design — they are transient layers); the wallpaper shows on the pages beneath and around them.
- The brand strip does not appear in the wide (≥4-column) desktop dashboard layout, whose grid is height-fitted; phone, tablet and two-column windows have it.
- The theme migration runs on Android (the acceptance platform). An existing desktop install keeps the old blue until the user picks the brand swatch in the theme page; fresh installs everywhere default to the brand color.
- If the user had deliberately picked exactly the old stock blue as a custom color, the one-time theme migration rewrites it to the brand color once; they can re-pick blue from the swatches afterwards (it remains in the list) and it will stick.

## Round 5 — Furina splash screen and install identity (2026-12-07)

User feedback after the round-4 acceptance: the launch page still showed the stock FlClash look (plain light background + the FlClash gradient logo), and the system installer showed the app name "FlClash debug" with the stock FlClash icon. The first-open declaration page (stock FlClash, shown before this) stays unchanged by the user's explicit choice.

### Splash page — layer identification (conclusion)

The page in the user's screenshot is the **Android 12+ system splash screen**, not a Flutter page:

- `android/app/src/main/res/values-v27/styles.xml` `LaunchTheme` set `windowSplashScreenBackground=@color/ic_launcher_background` (#F7F9FB, the plain light background) and `windowSplashScreenAnimatedIcon=@drawable/ic_launcher_foreground` (the stock gradient vector logo). `MainActivity.kt` does not call `installSplashScreen`, so the system renders this theme as-is.
- The base `values/styles.xml` `LaunchTheme` had no `windowBackground`, so the pre-Android-12 path showed the theme default before Flutter's first frame.
- On the Flutter side there is no dedicated splash page; the only pre-shell frame is `HomePage`'s `!hasViewSize` branch, which returned a plain page-colored `ColoredBox`.

### Artwork source

Official miHoYo artwork from the biligame Genshin Impact WIKI （原神 WIKI), file `芙宁娜立绘2.png` — the official Furina character-introduction poster (full body, Ousia form, blue-white palette), 750×1899, saved in staging as `icon-art/furina_art.png`. Rejected candidates: `芙宁娜.png` (only a 106×106 avatar), `芙宁娜立绘.png` (carries a third-party uploader watermark), `芙宁娜抽卡立绘.png` (stored damaged on the wiki, glitch-block edges). No fan art was used. Derivations (visually verified): `furina_vertical.jpg` (1080×1920 — the full poster centered over a blurred, lightened cover-fill of itself) and `furina_splash_icon.png` (864×864 square crop centered on the face/upper body, face inside the splash circle safe zone).

### Changes

1. **Built-in Furina wallpaper** (commit `2e37e14d19fe`): `assets/images/furina_wallpaper.jpg` (= `furina_vertical.jpg`); `lib/views/wallpaper.dart` gains `builtinFurinaWallpaperId='builtin-furina'`, `builtinFurinaWallpaperAsset='assets/images/furina_wallpaper.jpg'`, and a shared `_applyBuiltinArtwork` helper used by both built-ins; the wallpaper page lists "内置壁纸 · 芙宁娜" right after the Cyrene entry. Same pattern as round 4: fixed id, pure activation function, never duplicated, not force-enabled by default. `test/models/wallpaper_test.dart` gains a both-builtins-coexist test.
2. **Native splash** (commit `767da453bfaf`): new `drawable-nodpi/splash_furina.png` (the square crop), `drawable-nodpi/launch_furina.jpg` (the vertical artwork), `drawable/launch_background.xml` (layer-list: `splash_background` color + `launch_furina` bitmap, gravity=fill), and `values/colors.xml` (`splash_background` = `#DCEFF8`). `values/styles.xml` and `values-night/styles.xml` `LaunchTheme` gain `android:windowBackground=@drawable/launch_background` (covers the pre-12 path); `values-v27/styles.xml` and `values-night-v27/styles.xml` set `windowSplashScreenBackground=@color/splash_background` and `windowSplashScreenAnimatedIcon=@drawable/splash_furina`. The night splash no longer uses #121212, so the light artwork blends in both modes.
3. **Flutter first frame** (commit `8659692d6036`): `HomePage`'s `!hasViewSize` branch now returns a `_StartupSplash` widget — a `ColoredBox(0xFFDCEFF8)` with the built-in Furina wallpaper asset on top (`BoxFit.cover`). Rationale: at the first frame the user's wallpaper cannot be known synchronously (`WallpaperController` loads asynchronously when the shell mounts), so the built-in Furina art is the deterministic fallback; once the shell is up, a set wallpaper takes over through the existing wallpaper layer. No initialization timing or logic changed. The upstream test `test/pages/home_test.dart` "the frame before the view size is known paints the page" asserted the old page-color fill; it was updated (commit `34b0bf3ddc47`) to assert the splash base color `0xFFDCEFF8` — the only test change in this round.
4. **Install identity** (commit `791b8b39291c`): root cause — `android/app/src/debug/AndroidManifest.xml` (debug source set) overrode the application label with the literal `FlClash Debug` and the icon with `@mipmap/ic_launcher` via `tools:replace`, and CI builds the debug build type, so the merged manifest — and therefore the system installer and Settings — showed that label and the stock icon even though round 4 had set `app_name` （星涟） and the launcher aliases; the main manifest's application `android:icon` was also still `@mipmap/ic_launcher`. Fix: the main manifest's application icon is now `@mipmap/ic_launcher_cyrene`, and the debug manifest was rewritten so the application and TileService labels are 星涟 and the icon is `@mipmap/ic_launcher_cyrene` (with an explanatory comment). The internal `appName` constant (`'FlClash'`, also the subscription-download User-Agent) is deliberately untouched; the signing configuration is unchanged (still the existing debug signing, so overlay install keeps working).

### Verification

- Run `47811710164` (commit `2e37e14d19fe`, Furina wallpaper): attempt 1 failed **only** the known code_forge caret-scroll flake; attempt 2 **success**.
- Run `47818055742` (commit `767da453bfaf`, native splash): attempts 1–3 each failed **only** the same caret-scroll flake (5,589 other tests passing); attempt 4 **success**.
- Run `47831475903` (commit `8659692d6036`, Flutter first frame): attempt 1 failed the one first-frame test described above (expected the old page color, got the new splash color) — a real expectation change, fixed by the test update; the caret-scroll flake did not appear.
- Run `47834561253` (commit `34b0bf3ddc47`, test update) **success** on attempt 1.
- Run `47838838951` (commit `791b8b39291c`, install identity) **success** on attempt 1 — Flutter tests, Go core tests, ARM64 build, artifact upload all green. Artifact: `LinkChain-arm64-debug` (see the CI section for size/expiry).

### Not yet implemented / verified （待用户复验）

- No device-level validation of this round: the real-device splash appearance (Android 12+ animated-icon splash and the pre-12 window-background path), the installer/Settings app name and icon after overlay install, and the first-frame handover from the native splash to `_StartupSplash` to the shell are CI-verified only in build/test logic, not observed on a device.
- The Android 12+ system splash shows the square `splash_furina` crop as the animated icon over the `#DCEFF8` background; the full vertical artwork appears on the pre-12 window background and in the Flutter first frame. How the two read as one sequence is a device-observation item.
- The first-frame splash always shows the built-in Furina art (deterministic fallback); a user-set wallpaper takes over only once the shell mounts, per the rationale above.

## CI

- `.github/workflows/linkchain-ci.yml` runs Flutter tests, Go core tests, builds the Android ARM64 Debug APK, and uploads the APK as artifact `LinkChain-arm64-debug` (14-day retention). It runs on pushes to `linkchain/stage0-bootstrap` that touch source, test, or workflow paths, and on manual dispatch. Concurrency is set to cancel in-progress runs, so intermediate runs cancelled by a subsequent push are expected and are not failures.
- Latest full green run: `47838838951` at commit `791b8b39291c` (see Round 5 verification above). Artifact: `LinkChain-arm64-debug` (137,228,116 bytes, expires 2026-12-21T14:34:19Z).
- Two upstream tests are intermittently flaky and unrelated to the LinkChain changes: the code_forge caret scroll widget test, and the clash provider download-race tests in `test/providers/clash_providers_action_test.dart` (a cache file deletion races the very download under test). Each has both passed and failed on identical trees; single occurrences are re-run rather than treated as regressions.
- No device VPN validation has been performed at any stage so far; CI success is build/test evidence only.
- Detailed handover instructions, architecture constraints, requirements, evidence, and next actions are in `HANDOVER_TO_MUSE.md`.

## Next work

1. Stage 6: final full acceptance on a real device by the user (no device validation has been performed at any stage so far). Stages 0–5 are complete, and the round-4 and round-5 fixes are built and CI-green; the user re-runs acceptance on the round-5 APK, including the wallpaper, the Cyrene icon after overlay install, the rebrand, the Furina splash sequence, and the installer name/icon.
