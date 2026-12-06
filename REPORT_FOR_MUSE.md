# LinkChain implementation report

Branch: `linkchain/stage0-bootstrap`

## Stage 0 — FlClash baseline migration

- Pinned upstream: `concord-net/FlClash`, tag `v0.9.5`.
- Migration workflow imports the pinned source into the development branch and applies LinkChain app identity.
- Android Gradle namespace remains `com.follow.clash` to preserve Kotlin `R` references; applicationId is `com.linkchain.app`.
- Display strings are changed to LinkChain.
- Original `main` branch is not the development target.
- ARM64 Debug APK build and artifact upload are configured in GitHub Actions.
- Verification: GitHub Actions run `47653226301` completed successfully, including ARM64 Debug APK build and artifact upload. Artifact: `LinkChain-stage0-arm64-debug` (128,458,956 bytes, expires 2026-12-20). No device VPN validation has been performed.

## Stage 1 — Subscription import

### Existing upstream capabilities confirmed by code review
- URL and file profile import, share-link import, profile auto-update.
- Subscription usage/expiry parsing from `subscription-userinfo`.
- Profile update writes a temporary file and validates before replacing the existing profile.
- Go share-link conversion is delegated to mihomo's `convert.ConvertsV2Ray`.

### LinkChain change made
- SSTP share links are now detected before mihomo conversion and produce an explicit message: recognized but unsupported by the bundled core, counted, and not written to the profile.
- Added a widget test asserting the SSTP message and that no profile/config is saved.
- Added SIP008 JSON normalization into mihomo Shadowsocks proxy definitions during profile file save/import. Required fields are checked; malformed entries produce an explicit error instead of being silently dropped.
- Added tests for SIP008 conversion, plugin option mapping, ordinary YAML/unrelated JSON pass-through, and malformed entries.

### Not yet implemented / verified
- sing-box JSON outbound normalization.
- Full per-item import report for all unsupported/malformed URI types.
- HTTP plaintext one-time warning and HTTPS-only automatic subscription update policy.
- Broader protocol/transport fixture matrix and passing CI; the latest Flutter test-and-build run is still in progress.

## Stage 2 — Proxy selection

### Existing upstream capabilities confirmed by code review
- Selected proxy mapping is persisted in the profile.
- Proxy changes call the core API; failures roll back the optimistic selection and surface an error.
- Proxy groups are refreshed after selection.

### Not yet implemented / verified
- Explicit UI interaction test for the outermost selector.
- Automatic group ordering/selection behavior requested for LinkChain.
- Core `now` synchronization and stale-selection fallback behavior.
- Device-level manual switching validation.

## CI

- `.github/workflows/linkchain-ci.yml` runs Flutter tests, Go core tests, builds Android ARM64 Debug APK, and uploads the APK.
- CI is configured to run when source, test, or workflow files change.
- Stage 0 build/upload run `47653226301` is green. Latest full test-and-build CI run `47654626379` (commit `d6d9dd93965bf574ad23d55c76b178bbec5ee513`) had reached Flutter tests at last check; Go tests/build/upload remain pending. No full-suite green result is claimed.
- Detailed handover instructions, architecture constraints, requirements, evidence, and next actions are in `HANDOVER_TO_MUSE.md`.

## Next work

1. Finish and verify the latest Flutter/Go/Android CI run.
2. Review SIP008 normalizer and expand edge-case tests.
3. Add sing-box JSON normalization with fixtures and explicit skip reasons.
4. Complete Stage 2 selector behavior and tests.
5. Re-run full CI and update this report with actual results.
