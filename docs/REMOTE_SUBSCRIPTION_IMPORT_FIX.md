# Remote Subscription URL Import Fix

## Scope
Fix the node import dialog routing for remote subscription endpoints without weakening credential transport security.

## Root cause
The import dialog only called `SubscriptionFetcher.fetch()` when the input started with `https://`. An HTTP subscription URL was instead passed directly to the offline node URI parser. The parser treated `http://...` as an HTTP proxy URI and reported a misleading missing/invalid port error.

## Changes
- Added `SubscriptionUrlPolicy.isRemoteSubscriptionAddress()` to recognize HTTP(S) URLs with a non-root path or query as remote subscription endpoints.
- Updated the import dialog to route recognized remote subscription URLs through `SubscriptionFetcher`, for both HTTP and HTTPS.
- Kept the existing strict policy that only HTTPS requests are fetched. HTTP endpoints now reach the fetcher and return the explicit security error: `为保护订阅凭据，目前只允许 HTTPS 订阅地址`, rather than the misleading proxy-port parse error.
- Added unit coverage for HTTP/HTTPS subscription URL recognition and for distinguishing a conventional HTTP proxy URI.

## Security decision
The supplied URL contains a token in its query string. Fetching it over plain HTTP would expose that token to network observers and potentially allow interception or modification of the subscription response. This patch deliberately does not silently enable cleartext HTTP. The service provider must offer HTTPS, or the subscription token should be rotated if it has already been exposed.

## Tests
- Existing test: plain HTTP subscription fetch is rejected with an HTTPS security message.
- New test: HTTP and HTTPS remote subscription endpoints are detected.
- New test: a conventional authority-style HTTP proxy URI is not misclassified as a remote subscription endpoint.
- GitHub Actions run is pending at report creation time; do not treat this report as a CI pass.

## Remaining follow-up
If the provider cannot offer HTTPS, a separate explicit user-consent design would be required before considering insecure HTTP support. Do not weaken the URL policy as part of this import-routing fix.
