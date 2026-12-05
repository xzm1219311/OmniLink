# HTTP Public Subscription Import: Security and Implementation Review

Review baseline: OmniLink main, after the HTTP subscription import consent implementation.

## 1. Observed failure and root cause

The node import dialog previously sent only HTTPS-looking input to the remote fetcher. An HTTP subscription endpoint was passed to the offline node URI parser, which interpreted the `http` scheme as a proxy-node URI and returned a misleading missing/invalid port error.

The first routing fix identified HTTP subscription URLs but still called a fetcher that categorically rejected HTTP. That corrected classification but did not make an HTTP-only provider usable. This follow-up completes the flow with explicit user consent.

## 2. Current behavior

- A URL with HTTP(S), a valid host, and a non-root path or query is treated as a remote subscription endpoint.
- HTTPS endpoints go directly to the subscription fetcher.
- HTTP subscription endpoints show a dedicated warning dialog before any network request.
- The warning states that the URL token, node list, and response can be observed or modified on an unencrypted network.
- Only tapping the explicit "我了解风险，继续" action passes `allowInsecureHttp=true` for that one import request.
- The default fetcher API remains deny-by-default: `SubscriptionFetcher.fetch(address)` does not permit HTTP.
- Ordinary URI-list proxy links continue through the offline parser.

## 3. Redirect protections

The fetcher continues to disable automatic redirect following and validates each redirect itself.

The updated policy:
- rejects HTTPS-to-HTTP downgrade;
- permits HTTP redirects only after the user has opted in;
- permits same-host, same-port redirects;
- permits the conventional same-host HTTP :80 to HTTPS :443 upgrade;
- rejects host changes and unexpected port changes;
- continues rejecting embedded URL credentials, fragments, malformed hosts, and invalid ports;
- retains the existing maximum of five redirects.

These restrictions reduce the risk of a redirect forwarding the subscription request to a different server.

## 4. Android cleartext transport setting

Android applications targeting modern API levels generally block cleartext HTTP by default. To make an explicitly approved HTTP subscription request work through `HttpURLConnection`, the manifest now sets `android:usesCleartextTraffic="true"`.

Important limitation: this is an application-wide platform permission, not a per-URL allowlist. The app's subscription UI still requires a one-time warning confirmation and the fetcher API remains deny-by-default, but the manifest setting means other app networking code is not platform-blocked from using cleartext. A future hardening task should consider isolating subscription fetching in a dedicated process/network stack or using a provider-specific HTTPS endpoint where possible. This broad platform permission must be included in Muse's security review.

## 5. Existing fetch limits retained

- Connect timeout: 12 seconds.
- Read timeout: 18 seconds.
- Maximum response size: 2 MiB.
- Maximum redirects: 5.
- Gzip response decoding remains supported.
- HTTP status errors remain surfaced to the caller.
- No live request was made to the user's token-bearing URL during this review.

## 6. Automated tests added or retained

- Plain HTTP fetch is rejected when no opt-in is supplied.
- HTTP URL policy requires explicit opt-in.
- HTTPS remains accepted by default.
- HTTP and HTTPS subscription URL classification is covered.
- Conventional HTTP proxy URI is not classified as a subscription endpoint.
- Same-host HTTP redirect is accepted after opt-in.
- HTTP-to-HTTPS upgrade on the same host is accepted.
- Cross-host redirects are rejected.
- Unexpected port changes are rejected.
- HTTPS-to-HTTP downgrade is rejected.
- Existing malformed URL, embedded credentials, fragment, invalid port, and redirect tests remain.

## 7. Files changed in this follow-up

- `app/src/main/java/com/omnilink/parser/SubscriptionUrlPolicy.kt`
- `app/src/main/java/com/omnilink/parser/SubscriptionFetcher.kt`
- `app/src/main/java/com/omnilink/MainActivity.kt`
- `app/src/test/java/com/omnilink/parser/SubscriptionFetcherTest.kt`
- `app/src/main/AndroidManifest.xml`

## 8. Muse verification checklist

Please independently inspect the current main branch and verify:

1. UI cannot trigger an HTTP request without the explicit warning confirmation.
2. HTTPS still works without the warning.
3. Ordinary HTTP proxy URI imports are not mistaken for subscription URLs.
4. `allowInsecureHttp` is passed only for the confirmed import and is not persisted as a global preference.
5. Redirect rules enforce same host and effective port, with only the HTTP :80 to HTTPS :443 upgrade exception.
6. Android manifest cleartext permission impact is correctly understood and accepted or rejected.
7. The fetcher still enforces timeouts, response size, gzip handling, status handling, and redirect count.
8. Kotlin/Compose code compiles and all unit tests pass.
9. Confirm whether the real provider endpoint returns a supported subscription body (Clash YAML, sing-box JSON, SIP008, or supported URI list). This cannot be proven from static code review alone; do not call the user's secret-bearing endpoint without their explicit authorization.

## 9. Verification boundary

This report describes code-level behavior and test coverage. It does not claim CI success, successful download from the public provider, successful parsing of that provider's response, or Android device validation. Those require the current Actions run and, later, an explicit real-device test.


## 10. Final source baseline and last review notes

Final implementation source commit at the time of this report update: `ed6cf6123390b3f47dad0272c6c62d913e54acc6`.

Additional static-review correction:
- URI inputs with no scheme (for example, malformed text) are handled with null-safe scheme checks and classified as non-subscription input instead of risking a null dereference.
- The default-deny HTTP test now asserts the explicit-consent-required error message.

CI for the final source baseline must be checked separately. The workflow was queued when this report was finalized; no green result is claimed here.
