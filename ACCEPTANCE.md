# OmniLink physical-device acceptance

Target device for the first pass: Samsung Galaxy S20+ / Android 13 / ARM64.

A green GitHub Actions run proves unit tests and APK compilation only. Mark a row as passed only after completing it on a real device.

## Install and basic lifecycle

- [ ] Install the latest ARM64 debug APK.
- [ ] Grant the Android VPN permission.
- [ ] Connect and disconnect once; confirm the foreground notification and app state agree.
- [ ] Force-stop and reopen the app; confirm node and subscription records remain available.

## Single-node traffic

- [ ] Import one known-working VLESS node and one other supported protocol.
- [ ] Connect with a single node.
- [ ] Open a normal HTTPS website from another app.
- [ ] Run the in-app exit-IP check and compare it with the expected proxy egress.
- [ ] Confirm disconnect restores direct connectivity.

## Automatic chain

- [ ] Select at least two candidates for the first hop and two for the second hop.
- [ ] Connect with chain mode enabled.
- [ ] Run the exit-IP check and verify the address belongs to the final hop.
- [ ] Make one candidate unavailable and confirm urltest selects a remaining candidate.
- [ ] Confirm no traffic escapes directly when the chain cannot be completed.

## Routing and DNS

- [ ] Test Global Proxy, Rule Routing, and Global Direct.
- [ ] Test a custom domain rule, IP/CIDR rule, and Android package rule.
- [ ] Confirm Chinese/local DNS behavior matches the selected routing mode.
- [ ] Use an independent DNS leak test while connected.

## Subscriptions

- [ ] Add an HTTPS subscription and confirm its URL is not displayed in plain text.
- [ ] Refresh it manually; confirm new nodes appear.
- [ ] Refresh it again; confirm old nodes from that source are replaced rather than duplicated.
- [ ] Enable automatic refresh and confirm WorkManager updates when network and battery policies permit.
- [ ] Remove a subscription; confirm imported nodes remain usable.

## Wallpapers

- [ ] Add multiple photos and videos through the system document picker.
- [ ] Restart the app and confirm the selected media remains accessible.
- [ ] Test sequential and random rotation at a short interval.
- [ ] Confirm videos loop and default to muted.
- [ ] Send the app to the background and confirm video playback pauses.
- [ ] Confirm rotation resumes when returning to the app.

## Data protection

- [ ] Confirm normal node and subscription records survive app restart.
- [ ] Confirm storage/decryption errors are surfaced and do not silently clear existing encrypted records.
