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
