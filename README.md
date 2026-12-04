# OmniLink

Android-first independent multi-core proxy client.

## Phase 1 foundation
- Kotlin + Jetpack Compose app shell
- Dashboard and navigation
- Node domain model
- Conservative URI parser entry point
- Core adapter contract
- Chain graph model and validation
- Single Android VpnService scaffold
- Unit tests and GitHub Actions build workflow

## Important limitations
This is an engineering foundation, not yet a working proxy client. No proxy core is bundled and no traffic is routed. VPN service is lifecycle scaffold only. Subscription fetching, production protocol parsing, DNS, routing, and cross-core chaining are future milestones.

## Build
Open in Android Studio with JDK 17, sync Gradle, then build the debug variant.

## Architecture rules
1. One VpnService owns the system VPN interface.
2. Core adapters must not create competing VPN sessions.
3. A protocol is supported only after parser, startup, traffic, shutdown, and regression tests pass.
4. Unsupported chain paths must fail validation explicitly.
5. Third-party binaries require license review, notices, ABI coverage, and reproducible build documentation before bundling.

Application source license: Apache-2.0. Third-party components retain their own licenses.


## Subscription parser module (Phase 2)

The first parser milestone is implemented in `app/src/main/java/com/omnilink/parser`:

- Input formats: Clash YAML, mihomo-flavoured YAML (with a conservative detector), sing-box JSON, SIP008 JSON, V2Ray Base64 URI lists, and plain URI lists.
- URI adapters: SS (including Base64 credentials), VMess, VLESS, Trojan, Hysteria, Hysteria2, TUIC, SOCKS4/5, HTTP(S), WireGuard, SSH, AnyTLS, and ShadowTLS.
- Import reports distinguish parsed nodes, explicitly skipped protocols, and malformed entries. SSR, Snell, Mieru, SSTP, OpenVPN, and OpenConnect are not silently discarded.
- Source-specific fields are retained in `Node.rawConfig`; this milestone does not claim that every protocol is ready to connect.
- Parser tests cover representative URI, YAML, JSON, Base64, unsupported-protocol, and malformed-input cases.

The parser consumes subscription text supplied by a caller. HTTP fetching, persistence, complete mihomo extension semantics, and core-specific outbound conversion remain separate milestones.
