# LinkChain implementation report

Branch: `linkchain/stage0-bootstrap`

## Stage 0 — FlClash baseline migration

- Pinned upstream: `concord-net/FlClash`, tag `v0.9.5`.
- Migration workflow imports the pinned source into the development branch and applies LinkChain app identity.
- Android Gradle namespace remains `com.follow.clash` to preserve Kotlin `R` references; applicationId is `com.linkchain.app`.
- Display strings are changed to LinkChain.
- Original `main` branch is not the development target.
- ARM64 Debug APK build and artifact upload are configured in GitHub Actions.
- Verification: migration and environment setup steps have passed in recent runs. APK build/upload are still pending at the time of this report; no device VPN validation has been performed.

## Stage 1 — Subscription import

### Existing upstream capabilities confirmed by code review
- URL and file profile import, share-link import, profile auto-update.
- Subscription usage/expiry parsing from `subscription-userinfo`.
- Profile update writes a temporary file and validates before replacing the existing profile.
- Go share-link conversion is delegated to mihomo's `convert.ConvertsV2Ray`.

### LinkChain change made
- SSTP share links are now detected before mihomo conversion and produce an explicit message: recognized but unsupported by the bundled core, counted, and not written to the profile.
- Added a widget test asserting the SSTP message and that no profile/config is saved.

### Not yet implemented / verified
- SIP008 JSON normalization.
- sing-box JSON outbound normalization.
- Full per-item import report for all unsupported/malformed URI types.
- HTTP plaintext one-time warning and HTTPS-only automatic subscription update policy.
- Broader protocol/transport fixture matrix and passing CI.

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
- Current Actions run results must be checked before claiming a green build.

## Next work

1. Get Stage 0 ARM64 APK artifact uploaded and validate the build.
2. Add SIP008 and sing-box JSON normalizers with fixtures and tests.
3. Complete Stage 2 selector behavior and tests.
4. Re-run full CI and update this report with actual results.
