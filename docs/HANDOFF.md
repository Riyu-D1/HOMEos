# HOMEos handoff

Last updated: 2026-12-11

This repository is the complete handoff source for the next Devin Cloud session. Do not rely on local files outside the repo. The user's product constraints remain authoritative: native Swift only, iPad mini 4/A8/2 GB RAM, iPadOS 15 deployment target, no server or bridge, no web-view UI, no SwiftUI frontend in this phase.

## Current stop-state handoff — 2026-12-11

This is the authoritative short state for the local Devin CLI takeover. Older sections below retain detailed evidence and historical context.

- `main` is still `94ad0c26d035fc37b7231ba543ae11185fc7f3d9`; nothing from stack #8 has merged.
- The implementation tip is branch `devin/1797008900-bound-event-streams`, one commit ahead of PR #33. Its pre-handoff code commit is `b1a7017792d4a127e2760d73e02e48fa2f852753`; the branch tip after this handoff edit is a docs-only commit on top of it. Do not open a PR for it in the cloud session because the user explicitly stopped new PRs; the local session may decide whether to open it.
- Exact validation immediately before this handoff edit: `swift test` passed **178/178 tests in 19 suites**. The code compiled and the working tree was clean. The full `test-local`/IPA/simulator matrix passed on PR #33 tip `21ec311dbc9844326b672d5e8a6d2310c6a74f72` with 175/175 tests, and an earlier superseded event-stream commit passed that matrix with 177/177; it was not rerun again after the stop instruction.
- Secret scan at the event-stream tip found no private keys or strong cloud/GitHub/Slack token markers outside fixtures; the older full-history scan described in `docs/progress.md` also found no real secrets. Fixture/test credentials remain synthetic.
- PR #33 is pushed through `21ec311dbc9844326b672d5e8a6d2310c6a74f72`. Devin Review triage for three rounds was completed; a fresh automated review of that commit was still running at stop time and must be checked before merging/restacking.
- In-progress but code-complete files on the tip branch: `Sources/HomeCore/Events/HomeEventBus.swift`, `AdapterEventBroadcaster.swift`, `AdapterHealthBroadcaster.swift`, `Tests/HomeCoreTests/EventBusTests.swift`, `docs/architecture.md`, `docs/frontend-contract.md`, `docs/progress.md` and this file. Next step: inspect the PR #33 review/CI state, then decide whether to open a PR for `devin/1797008900-bound-event-streams` and continue/merge the stack according to the user's current rules. Do not treat the bounded-event-stream branch as merged or reviewed.

## 0. Cloud-session orientation correction — 2026-12-11

The next cloud Mac revalidated `main` before writing feature code. Important corrections to the older local-machine evidence below:

- `swift build` passes on the cloud Mac.
- plain `swift test` **passes**: 58 tests in 14 suites. The previous `no such module 'Testing'` failure was specific to the prior local Mac's Xcode licence/`xcode-select` state.
- `./scripts/test-local.sh` also passes the same 58 tests, though its workaround is unnecessary on the cloud Mac.
- The generic iOS `xcodebuild` check **passes** with Xcode 26.6/iPhoneOS 26.5 SDK while linking `arm64-apple-ios15.0`.
- Xcode licence exit 69 is **not** reproduced on the cloud Mac.
- No iOS 15 simulator runtime is installed in Xcode 26.6; only iOS 26.5/27.0 runtimes are present. These can run an iOS-15-targeted build but cannot validate iOS 15 runtime behaviour.
- There is still **no unsigned `.ipa` script** on `main`, so it could not be run.
- `docs/licenses.md` does not exist yet, even though the user asked future sessions to read it; it must be written in the documentation milestone.
- `docs/frontend-contract.md` does not exist yet.
- GitHub Actions `main` has one failing `macos-build-test-ios` job. Earlier jobs failed before startup with reported account payment/spending-limit restrictions for macOS runners; current logs remain unavailable, but the same command sequence passes from a clean local checkout.

The rest of this file is the prior handoff. Treat machine-specific failure claims in sections 1 and 5 as historical local-Mac evidence unless confirmed again.

## 1. Prior local-machine verification evidence

### Local macOS results immediately before handoff

| Check | Exact result | Notes |
|---|---|---|
| `swift build` | **PASS**, exit 0 | Build completed successfully for the package and `homecore-cli` scaffold. |
| `swift test` | **FAILS BEFORE RUNNING TESTS**, exit 1 | Environment/toolchain failure only: every failure is `no such module 'Testing'` because `xcode-select` points at Command Line Tools and the installed Xcode licence is not accepted. No individual test failed. |
| `./scripts/test-local.sh` | **PASS**, exit 0 | **58 tests in 14 suites passed** in about 21.4 seconds after build. This script injects the installed Xcode toolchain paths needed for Swift Testing. |
| iOS `xcodebuild` check | **BLOCKED**, exit 69 | Command used: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer /Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -scheme HOMEos-Package -destination 'generic/platform=iOS' build CODE_SIGNING_ALLOWED=NO`. Xcode prints: `You have not agreed to the Xcode license agreements...` and exits 69. |
| GitHub Actions iOS build | **blocked before job startup** | `.github/workflows/ci.yml` is present and did trigger on push/PR, proving the workflow is discovered. The first jobs (push run `48683085057`, PR run `48683111632`) failed before any step because GitHub reported failed recent account payments/spending-limit restrictions for macOS runners. No source, test or workflow-step failure was reached. |

### Warning that does not currently matter

`./scripts/test-local.sh` emits a linker warning that `Testing.framework` was built for macOS 14 while the package targets macOS 13. It is a local toolchain-version mismatch warning only; all 58 tests still pass. It is not evidence of an iOS runtime problem.

### Passing suites

All suites passed in the final `./scripts/test-local.sh` run:

- `CapabilityValidationTests`
- `EventBusTests`
- `HomeControllerTests`
- `PersistenceTests`
- `TapoAdapterTests`
- `TapoCryptoTests`
- `TapoDeviceMapperTests`
- `TapoSmartProtocolTests`
- `TapoTransportTests`
- `HiveAdapterTests`
- `HiveAPIClientTests`
- `HiveAuthServiceTests`
- `HiveDeviceMapperTests`
- `HiveSRPTests`

No currently known test is flaky. One Hive event-ordering race in `failedWholeHomeRefreshMarksCachedDevicesStaleWithoutClaimingTheyAreOffline` was found during parallel full-suite execution and fixed by subscribing deterministically before starting the adapter; the fixed test passed in the final full run.

## 2. What is done and verified

### Repository/research/architecture foundation

- `docs/research.md` contains per-ecosystem feasibility classification, dependency pins, source links, risks and behavioural notes.
- `docs/architecture.md` contains the current no-server/no-bridge system design, Mermaid diagrams, adapter/capability model, authentication model, persistence/event design, implemented AI command/confirmation design and CLI/frontend boundaries. Optional bridge/Home Assistant-server implementation material has been removed; remaining mentions are explicit limitations or behavioural-reference context.
- The original product brief is preserved under `docs/brief/`.
- `AGENTS.md` records build/test and dependency/security rules for future agents.

### HomeCore foundation

Implemented under `Sources/HomeCore/`:

- domain identifiers, home/room/device models and capability model;
- typed command model and capability validation;
- device-state keys/values, event and health models;
- `IntegrationAdapter` and interactive-authentication protocols;
- `CredentialStore` protocol, in-memory store and Apple Keychain implementation;
- GRDB-backed persistence controller for integration/device/state/event/settings data;
- event bus/broadcasters and foreground-refresh behaviour in `HomeController`;
- public facade direction for a later SwiftUI frontend.

Verification is fixture/unit-test based only; there is no real UI or live-device integration yet.

### Tapo local adapter milestone

Implemented under `Sources/HomeCore/Tapo/`:

- UDP discovery framing/parsing primitives and XOR/reference CRC behaviour;
- KLAP v1/v2 cryptography and transport;
- AES `securePassthrough` transport and RSA key handling;
- SMART protocol envelopes, batching and error mapping;
- component/capability mapper for plugs/bulbs plus evidenced hub/power-strip children;
- adapter discovery, polling scaffolding, manual-host fallback and command execution for power/brightness/HSV/colour temperature/light effects;
- upstream-compatible `control_child` wrapping, child plug/switch power control, TRV setpoint/frost-protection control, temperature/humidity/contact/motion sensor state, battery state and parent-reported child availability.

Verified only against synthetic fixtures, scripted transport servers and independently derived reference vectors. No physical Tapo device has been contacted.

### Hive cloud adapter fixture milestone

Implemented under `Sources/HomeCore/Hive/`:

- Hive SSO configuration scraping;
- AWS Cognito user-pool SRP implementation using pure-Swift `BigInt` and CryptoKit HMAC/SHA-256;
- interactive username/password login and SMS challenge continuation;
- remembered-device registration, remembered status check and device-password-verifier login;
- refresh-token rotation handling, refresh at 90% lifetime and pyhive-style relogin retry behaviour;
- Cognito error mapping and device forget/sign-out;
- Beekeeper `/1.0/nodes/all` client using the raw ID token in `Authorization` (no `Bearer` prefix) and pinned pyhive headers/timeouts;
- whole-home single-flight fetch, 120-second effective polling gate, approximately 30-second retry after failure, stale-state publication and post-write verification refresh;
- product mapping for heating, TRV control, hot water, active plugs, warm-white/tuneable/colour-tuneable lights, contact sensors and motion sensors;
- command payloads for heating/hot-water modes and boost, light/plug power, brightness, colour temperature and HSV;
- adapter-specific heating/TRV and hot-water weekly schedule read/replace with whole-week validation, nested JSON writes and post-write verification;
- offline-device write rejection before network I/O;
- redaction of stored/pending credentials, device secrets, tokens and JWT-shaped strings in user-facing error/health messages.

Verification is extensive but still fixture/scripted-reference based for successful behaviour. In particular, deterministic synthetic vectors validate password-SRP and device-SRP keys/signatures, and the adapted pyhive anonymised `/nodes/all` payload validates real response shapes. A deliberately invalid live Hive login has now validated SSO/Cognito behaviour up to wrong-password rejection, but no valid Hive account or device has been contacted.

### Ring native cloud adapter milestone

Implemented under `Sources/HomeCore/Ring/`:

- form-encoded password/2FA OAuth login with Basic client authentication, hardware-ID persistence, single-flight refresh-token rotation and wrapped `ring-client-api` refresh-token decoding;
- Ring session creation/recreation, authenticated device fetch, pinned doorbell-history fetch, freshness-bounded snapshot/recording URL helpers, floodlight and siren endpoints;
- camera/doorbell mapping into camera, connectivity, battery, motion/ding event-history, camera-light and siren capabilities, including upstream-style suppression of lagging cloud state immediately after light/siren writes;
- one-minute polling with old-event baseline suppression and honest degraded health because realtime push/live view are unavailable in the native baseline;
- HomeController capability routing, with siren marked sensitive in the shared command model;
- a root-cause event-broadcaster fix so late facade observers replay the adapter's latest device snapshot instead of missing initial discovery.

Verification is scripted-cloud/synthetic-fixture based for successful behaviour. A deliberately invalid live Ring login attempt reached `oauth.ring.com` but returned Cloudflare HTTP 406; the pinned Python reference client also returned 406 from the same VM, so this is not evidence of a HOMEos-specific wire-shape defect. No valid Ring account or camera has been contacted. Realtime push and WebRTC live view remain unavailable under the user's no-server/no-bridge constraint.

### homecore-cli adapter command milestone

Implemented under `Sources/HomeCoreCLI/` with `Sources/homecore-cli/main.swift` as a thin executable entry point:

- `login` for Tapo, Hive and Ring through `InteractiveAuthenticatingAdapter`, including mandatory interactive hidden password/verification-code/refresh-token entry;
- `list` for discovered devices in stable text rows or JSON;
- `control` for every typed capability command currently in `DeviceCommand`, with device-ID/name matching, capability validation before adapter execution and `--yes` required for sensitive thermostat/hot-water/siren commands;
- `schedule` for Hive heating/hot-water weekly schedules, with canonical JSON output, JSON-file replacement and `--yes` required for writes;
- production adapter construction for `tapo.main`, `hive.main` and `ring.main`, using the production `CredentialStore` implementation rather than files, SQLite or committed secrets.

Verification uses fake adapters for CLI behaviour plus the existing scripted Tapo/Hive/Ring adapter tests. `swift run homecore-cli help` was smoke-tested, and `swift run homecore-cli list ring` without credentials fails cleanly with `Ring credentials are missing` without contacting Ring. Deliberately invalid Hive/Ring logins have been exercised live through the CLI, but no valid account or device has been exercised yet.

### Frontend contract and integration lifecycle milestone

Implemented the missing facade lifecycle needed by the future SwiftUI phase:

- `IntegrationAdapterFactory` canonical `tapo.main`/`hive.main`/`ring.main` instances and adapter construction;
- `HomeController.configureIntegration`, persisted integration restoration on startup, integration/adapter lookup and persisted adapter-health updates;
- production `HomeController.makeDefault()` now uses an Application Support SQLite path instead of an accidental in-memory database;
- adapter `.devicesChanged` refreshes preserve missing devices during lossy rediscovery and mark them stale/unreachable;
- `docs/frontend-contract.md` defines startup, lifecycle, onboarding/authentication, snapshots, events, commands, capability/state interpretation, adapter health, Ring media helpers, security rules and unimplemented gaps;
- `docs/licenses.md` records direct dependency licences, reference-only upstream licences and fixture provenance.

Facade behaviour is unit-tested with in-memory persistence/fake adapters. No product UI work has been started.

### Unsigned IPA and simulator smoke milestone

Implemented a native iPad-only `App/` diagnostics host. It is deliberately not the product UI: a SwiftUI lifecycle shell starts `HomeController`, performs a Keychain round trip, performs Security.framework RSA key generation, and hosts the plain UIKit diagnostics controller used for backend validation.

Implemented project/scripts:

- `HOMEos.xcodeproj` is generated from `project.yml` with XcodeGen, committed for ordinary builds/CI, and uses the local `HomeCore` package with an iPadOS 15.0 deployment target.
- `scripts/build-unsigned-ipa.sh` builds the app for generic iOS without an Apple signing identity, ad-hoc/fake signs it with minimal TrollStore keychain and multicast entitlements, validates the Mach-O/deployment target/plist/ZIP members, and writes `build/unsigned-ipa/HOMEos-unsigned.ipa`.
- `scripts/test-ios-simulator.sh` builds a simulator variant, verifies the linker-embedded application-identifier entitlement section, installs it on an available iPad simulator, launches it with `--self-test-and-exit`, and requires `HOMEOS_SIMULATOR_TEST: PASS`.
- `.github/workflows/ci.yml` now checks generated-project drift, runs the HOMEos UI test, builds the IPA and runs the simulator smoke test after `swift build`/`swift test`.

“Unsigned IPA” means no Apple signing identity/provisioning profile, not a completely signatureless binary. This matches the documented TrollStore requirement to preserve keychain entitlements; TrollStore may re-sign the app during installation.

Verified locally on the cloud Mac: the IPA script completed and produced `build/unsigned-ipa/HOMEos-unsigned.ipa` (about 2.5 MB with the diagnostics shell), and the simulator smoke script printed `HOMEOS_SIMULATOR_TEST: PASS` on an available modern iPad simulator. No iPadOS 15 simulator runtime exists in the cloud image, and no physical iPad mini 4/TrollStore installation has been performed. Local-network permission, multicast/broadcast behaviour, Keychain entitlements and memory use still require physical-device validation.

### Diagnostics shell milestone

`App/Diagnostics/DiagnosticsViewController.swift` is now a minimal backend diagnostics controller hosted by the SwiftUI lifecycle shell rather than only a packaging smoke label. It remains deliberately separate from the future product UI. It provides:

- Tapo/Hive/Ring sign-in prompts, including one-time-code continuation;
- integration health, manual refresh and sign-out buttons;
- a plain device list with canonical state summaries;
- safe one-touch controls for power/camera-light switches plus small brightness/thermostat/boost/hot-water actions where capabilities exist;
- a capped local event log;
- uptime, current/peak resident memory, start/current/lowest battery, current/worst thermal state and command counters for foreground stability validation;
- startup Keychain/Security checks and the existing `--self-test-and-exit` simulator smoke path.

The diagnostics app was built and launched on an available modern iPad simulator; its startup smoke output and UI launch test pass. Exact physical installation instructions are in `docs/trollstore-debug-install.md`. It has not yet been installed on the physical iPad mini 4, and no real account/device validation has been performed from it.

## 3. In-progress work and next concrete steps

### 3.1 Hive adapter live validation and deferred capability work

Relevant files:

- `Sources/HomeCore/Hive/HiveAdapter.swift`
- `Sources/HomeCore/Hive/HiveAuthService.swift`
- `Sources/HomeCore/Hive/HiveCognitoClient.swift`
- `Sources/HomeCore/Hive/HiveAPIClient.swift`
- `Sources/HomeCore/Hive/HiveDeviceMapper.swift`
- `Sources/HomeCore/Hive/HiveSRP.swift`
- `Tests/HomeCoreTests/Hive*Tests.swift`
- `Tests/HomeCoreTests/Fixtures/hive/`

Next concrete steps, in order:

1. Exercise the adapter through `homecore-cli login/list/control` against the user's real Hive account; do not hardcode credentials. Set `HOMECORE_CAPTURE_DIR` outside the repository so the sanitized live-response harness records diagnostic evidence.
2. Validate live SSO configuration scraping, first password login, SMS challenge, remembered-device registration and subsequent remembered-device login.
3. Validate Beekeeper token acceptance, refresh rotation, rate limiting, grouped heating behaviour, TRV writes and boost `props.previous` restoration on real devices.
4. Validate account temperature-unit behaviour on a real Fahrenheit account if available. Current conversion follows HA/pyhive account-unit semantics, but upstream documentation is inconsistent and the pinned fixture is Celsius.
5. Measure optimised SRP login cost on the actual iPad mini 4/A8. A focused release-build test now completes the cloud-Mac password-SRP path in 0.064 seconds versus roughly 18 seconds in unoptimised debug tests, confirming that debug cost is dominated by optimisation level; this is still not evidence about release-mode A8 performance.
6. Schedule reading/replacement is now implemented and fixture-tested, but still requires live-account verification. Only after live validation, consider Sense safety sensor types, siren/alarm semantics, hub diagnostics and Hive actions. These are deliberately not represented by generic/inaccurate capabilities.

### 3.2 CI/iOS validation

Relevant file:

- `.github/workflows/ci.yml`

Next concrete steps:

1. Make the repository public or otherwise restore GitHub Actions runner availability.
2. Confirm `swift build`, `swift test`, `scripts/build-unsigned-ipa.sh` and `scripts/test-ios-simulator.sh` pass on the macOS runner.
3. If the runner's older Xcode/simulator image exposes compatibility problems, pin an appropriate newer macOS/Xcode runner image rather than weakening the iOS 15 deployment target.

### 3.3 Tapo live-device validation

Relevant files:

- `Sources/HomeCore/Tapo/`
- `Tests/HomeCoreTests/Tapo*Tests.swift`

Next concrete steps:

1. Run `homecore-cli login/list/control` against the user's actual Tapo devices from this Mac, which is expected to be on the home LAN. Validate both discovery and any needed manual-host fallback.
2. Validate UDP broadcast behaviour and iOS local-network permission on the iPad.
3. Validate KLAP/AES interoperability against real firmware and manual-host probing.
4. Decide whether to port legacy XOR control transport and smart-camera transport.

## 3.4 Current user-action blockers — 2026-12-11

These are not code tasks Devin can complete unilaterally:

1. Accept the Xcode licence/run first launch on this local Mac so xcodebuild-dependent IPA and simulator flows can run locally. The direct Swift build/test workaround remains available meanwhile.
2. Type real Tapo/Hive/Ring credentials directly into the interactive Terminal prompts when Devin opens them. Do not send credentials in chat. SMS/2FA codes must also be typed into the prompt when requested.
3. Install the unsigned diagnostics IPA through TrollStore on the physical iPad mini 4 using `docs/trollstore-debug-install.md`, then keep it foregrounded for stability/memory/reconnect measurements and physically trigger doorbell/motion events if Ring event validation is desired.

## 4. Work not started, in the original plan order

1. **Close the remaining definition-of-done gaps** — make the repository public/restore Actions, get CI green, merge the open stack only when green, validate real Tapo/Hive/Ring accounts/devices, and install the IPA through TrollStore on the physical iPad mini 4. The backend code/test/package milestone is locally complete but not live-proven.

The older research plan's optional Ring/Home Assistant bridge work is **not** a next step under the user's current hard constraint: no server or bridge of any kind is to be built.

## 4A. Definition-of-done audit at the unsigned-IPA milestone

Locally verified at the top-of-stack implementation state:

- `swift build` passes.
- `swift test` passes **178/178 tests in 19 suites** at the pre-handoff code tip `b1a7017792d4a127e2760d73e02e48fa2f852753`. `./scripts/test-local.sh`, the IPA build and simulator smoke last passed at PR #33 tip `21ec311dbc9844326b672d5e8a6d2310c6a74f72` with 175/175 tests; they were not rerun after the final docs-only handoff edit because the user explicitly stopped new work.
- `scripts/build-unsigned-ipa.sh` performs the generic iOS build, links an arm64/minimum-iOS-15.0 executable and produces `build/unsigned-ipa/HOMEos-unsigned.ipa`.
- `scripts/test-ios-simulator.sh` passes on an available iPadOS 26.5 iPad simulator and verifies HomeCore startup, Keychain CRUD/update/delete and Security RSA generation through `HOMEOS_SIMULATOR_TEST: PASS`.
- Tapo, Hive and Ring adapters are implemented through the capability model and `HomeController`; `homecore-cli` implements login/list/control for all three.

Not verified / definition-of-done blockers:

- No valid user-owned Tapo/Hive/Ring account or device has been validated. Hive and Ring negative-login paths have been probed live with deliberately invalid example credentials, but all successful ecosystem proof is synthetic/recorded/fake-response testing.
- No physical iPad mini 4/TrollStore installation has been performed. Runtime Swift-library compatibility, local-network permission, Keychain entitlements, memory use and actual device control remain hardware-validation tasks.
- No iPadOS 15 simulator runtime exists in the cloud image; simulator evidence is from iPadOS 26.5.
- SwiftPM's simulator test host could not receive the Keychain entitlement, so the focused Keychain/Security proof is the entitlement-bearing app-shell smoke path rather than the whole unit suite on a simulator.
- CI is not green: all macOS jobs fail before useful logs are retrievable (`BlobNotFound`). Earlier startup failures reported account payment/spending-limit restrictions for macOS runners. The full CI command sequence passes from a clean local checkout, so the failure is environmental/runner-side rather than reproduced source breakage. CI triggers are now limited to pull requests, manual dispatches and `main` pushes to avoid duplicate stacked-branch macOS jobs.
- No PR in stack #8 has merged into `main`; `main` remains `94ad0c26d035fc37b7231ba543ae11185fc7f3d9`.

## 5. Known failures, risks and open questions

### Environment/toolchain

- Local plain `swift test` fails before running tests with `no such module 'Testing'` because of the machine's Command Line Tools/Xcode licence state. Use `./scripts/test-local.sh` locally.
- Local iOS `xcodebuild` exits 69 until the user accepts the Xcode licence with `sudo xcodebuild -license`.
- The user's Mac had severe disk pressure earlier. Space is sufficient at handoff time, but avoid clean builds and large unnecessary artifacts.
- GitHub Actions macOS jobs fail before useful logs are available. Earlier startup failures reported account payment/spending-limit restrictions, and exact current failure logs cannot be retrieved through the available tooling.

### Platform/portability

- Plain Linux Swift is **not currently a supported verification target** for this package. The crypto code imports Apple-only `CryptoKit`/`CommonCrypto` directly, and Keychain/RSA functionality depends on Security.framework. Domain logic is mostly portable in principle, but do not claim Linux build/test support without first introducing a portable crypto abstraction/dependency and validating it.
- macOS/Xcode are required for Keychain/Security framework behaviour, iOS builds, any future unsigned `.ipa` packaging and real iPad installation validation.
- GitHub Actions `macos-26` is the intended cloud validation environment because its default Xcode 26.6 toolchain matches the validated cloud-Mac toolchain; the runner OS does not change the iOS 15 deployment target.

### Tapo open questions

- Real firmware may choose TPAP/SPAKE2+ or other unsupported encryption; current behaviour must detect/report this rather than pretending support.
- UDP broadcast, router client isolation and iOS local-network privacy permission are unvalidated.
- KLAP/AES fixture success does not prove real firmware interoperability.
- Energy methods and light-effect details vary by model/firmware.
- Hub/power-strip child lists, `control_child` acceptance, TRV frost-protection semantics, child pairing/removal timing and real sensor reporting need live-device validation.

### Hive open questions

- Live Cognito/SMS/device-registration behaviour can differ from scripted fixtures.
- Fahrenheit-account min/max semantics need live evidence. The implementation treats explicit `minHeat`/`maxHeat` as account-unit values and the hard-coded fallback 5–32 as physical Celsius bounds.
- Group heating products and TRV writes need live validation.
- Boost restoration depends on server-maintained `props.previous` and needs real-device confirmation.
- Hive cloud rate limits are unknown; the 120-second polling gate follows effective pinned HA/pyhive behaviour rather than an official limit.
- `nathermostat` is present in the pyhive fixture but is deliberately unsupported because it is absent from pinned HA's supported product map.
- Sense safety detections and siren/alarm behaviour must not be mapped onto generic motion/light capabilities. In particular, `SIREN001` warm-white-light-shaped hardware is explicitly omitted rather than exposed as a lamp.

### Ring open questions

- No valid live Ring account or camera has been contacted; successful Ring behaviour is scripted-cloud/synthetic-fixture verified only. A negative live login attempt and the pinned Python reference both received Cloudflare HTTP 406 from the cloud VM, so valid-account validation should be repeated from the user's network/device.
- Realtime push and live view are unavailable in the native baseline. FCM push depends on Android push-receiver semantics and WebRTC live view is too heavy/risky for the A8 target; a bridge would solve these but is forbidden by the current user constraint.
- Ring's official private-app API is strategically important but requires a server backend, developer onboarding/allowlisting, public webhook infrastructure for push-style events and possibly a paid Ring Protect plan/trial. It is not compatible with the current no-server/no-bridge baseline.
- Subscription, Ring Edge/end-to-end-encryption, per-model light/siren support, snapshot freshness and event-history latency need live-account validation if the user later supplies credentials interactively.

## 6. Decisions made so far and why

1. **Home Assistant core is the behavioural reference, not a runtime dependency.** The project ports behaviour from maintained HA integrations and their pinned libraries instead of embedding HA.
2. **Exact behavioural pins used so far:**
   - Tapo: HA `tplink` behaviour with pinned `python-kasa==0.13.0`; `plugp100` and MIT `tapo-rs` are secondary references.
   - Hive: HA `hive` with pinned `pyhive-integration==1.0.10`.
   - Ring: HA `ring` with pinned `ring-doorbell==0.11.0`; MIT `ring-client-api` is the behavioural reference for the reverse-engineered native REST/auth/media implementation.
3. **No GPL implementation or fixture copying.** `python-kasa`/`plugp100` are behavioural references only. The Hive `/nodes/all` fixture is copied/adapted from MIT-licensed pyhive with attribution and licence in `Tests/HomeCoreTests/Fixtures/hive/`.
4. **Canonical Celsius inside HomeCore.** Hive account-unit conversion belongs at the adapter boundary because HA/pyhive label raw values with the account unit rather than converting them.
5. **No invented capabilities.** Unsupported Hive products are omitted. Motion sensors use a read-only `motionSensor` capability rather than realtime `motionEvents`; boost duration has no invented 360-minute ceiling because no solid upstream evidence was found.
6. **Hive is cloud polling only.** The adapter uses a 120-second effective default gate, single-flight whole-home fetch, immediate refresh after successful writes and stale marking after failure. It does not pretend motion/contact changes are realtime pushes.
7. **Credentials never belong in SQLite or repo files.** They are behind `CredentialStore`/Keychain. AI providers receive only redacted device names/capabilities/states through opaque per-request references, never credentials, canonical/native IDs or integration metadata.
8. **GRDB and BigInt are exact dependency pins.** GRDB supports the persistence target; BigInt is pure Swift and supports the required Cognito modular arithmetic without porting AWS SDK code. Do not float dependency versions.
9. **No server or bridge is part of the current product.** Ring realtime push/live-view gaps are documented and exposed as degraded/unsupported rather than routed through a hidden service.
10. **No SwiftUI frontend in this phase.** The deliverable is a clean core API, CLI validation path and documentation.

## 7. Exact commands

### On a correctly configured macOS development machine

```bash
cd /path/to/HOMEos

# Normal package build and test. Both pass on the cloud Mac/Xcode 26.6 toolchain.
swift build
swift test

# Compatibility fallback for machines whose xcode-select/licence state breaks plain SwiftPM testing.
./scripts/test-local.sh

# Focused test examples.
./scripts/test-local.sh --filter HiveDeviceMapperTests
./scripts/test-local.sh --filter HiveAdapterTests.fahrenheitAccountsReceiveFahrenheitWireSetpoints

# Show CLI usage. Login/list/control commands are implemented for Tapo, Hive and Ring; schedule read/write is implemented for Hive.
swift run homecore-cli help

# Interactive live validation with sanitized diagnostic capture. Keep the capture directory outside the repo and review it before sharing.
HOMECORE_CAPTURE_DIR="$HOME/homeos-captures/hive" swift run homecore-cli login hive

# Build the unsigned TrollStore IPA smoke package.
./scripts/build-unsigned-ipa.sh

# Run the iOS-simulator HomeCore/Keychain/Security smoke test.
./scripts/test-ios-simulator.sh
```

`scripts/test-local.sh` is only a compatibility fallback; it is not the preferred command on a correctly configured machine.

### In a clean CI/dev environment

```bash
git clone https://github.com/Riyu-D1/HOMEos.git
cd HOMEos
swift build
swift test
```

Use macOS for the above. Do not assume Linux succeeds until Apple-crypto dependencies are abstracted or replaced.

## 8. Git/branch context at handoff

The historical local branches (`research/feasibility` through `implementation/hive-adapter`) were superseded by the cloud-session stack. PRs #1–#5 are merged. `main` remains `94ad0c26d035fc37b7231ba543ae11185fc7f3d9`. Stack #8 is unmerged in this merge order:

1. [PR #6](https://github.com/Riyu-D1/HOMEos/pull/6) `devin/1796950207-cloud-orientation` — correct cloud orientation evidence.
2. [PR #7](https://github.com/Riyu-D1/HOMEos/pull/7) `devin/1796950372-ring-adapter` — implement the native Ring adapter.
3. [PR #9](https://github.com/Riyu-D1/HOMEos/pull/9) `devin/1796951600-homecore-cli` — implement homecore-cli adapter commands.
4. [PR #10](https://github.com/Riyu-D1/HOMEos/pull/10) `devin/1796953200-frontend-contract-licenses` — document frontend contract and integration lifecycle.
5. [PR #11](https://github.com/Riyu-D1/HOMEos/pull/11) `devin/1796960000-unsigned-ipa` — build the unsigned TrollStore smoke IPA.
6. [PR #12](https://github.com/Riyu-D1/HOMEos/pull/12) `devin/1796979427-backend-cleanup` — remove server and bridge leftovers.
7. [PR #13](https://github.com/Riyu-D1/HOMEos/pull/13) `devin/1796981400-facade-lifecycle` — refine integration and room lifecycle.
8. [PR #14](https://github.com/Riyu-D1/HOMEos/pull/14) `devin/1796983200-ai-confirmations` — implement AI command confirmations.
9. [PR #15](https://github.com/Riyu-D1/HOMEos/pull/15) `devin/1796985523-hive-schedules` — implement Hive weekly schedules.
10. [PR #16](https://github.com/Riyu-D1/HOMEos/pull/16) `devin/1796987026-diagnostics-shell` — add the backend diagnostics app shell.
11. [PR #17](https://github.com/Riyu-D1/HOMEos/pull/17) `devin/1796988000-ring-reconnect-health` — publish Ring polling recovery health.
12. [PR #18](https://github.com/Riyu-D1/HOMEos/pull/18) `devin/1796995294-facade-loading-contract` — track overlapping facade work.
13. [PR #19](https://github.com/Riyu-D1/HOMEos/pull/19) `devin/1796995925-sanitized-http-capture` — add the sanitized live HTTP capture harness.
14. [PR #20](https://github.com/Riyu-D1/HOMEos/pull/20) `devin/1796995925-live-validation-handoff` — update live-validation handoff state.
15. [PR #21](https://github.com/Riyu-D1/HOMEos/pull/21) `devin/1796995925-ci-runner-toolchain` — align CI toolchain and record release SRP cost.
16. [PR #22](https://github.com/Riyu-D1/HOMEos/pull/22) `devin/1796995925-diagnostics-stability` — track diagnostics stability counters.
17. [PR #23](https://github.com/Riyu-D1/HOMEos/pull/23) `devin/1796995925-ring-write-lag` — suppress lagging Ring command state.
18. [PR #24](https://github.com/Riyu-D1/HOMEos/pull/24) `devin/1796995925-parallel-refresh` — refresh integrations independently in parallel.
19. [PR #25](https://github.com/Riyu-D1/HOMEos/pull/25) `devin/1796995925-sanitized-error-text` — sanitize persisted diagnostic errors.
20. [PR #26](https://github.com/Riyu-D1/HOMEos/pull/26) `devin/1797004096-foreground-refresh-lifecycle` — avoid duplicate foreground adapter syncs.
21. [PR #27](https://github.com/Riyu-D1/HOMEos/pull/27) `devin/1797004855-bounded-persistence-history` — bound persisted activity history.
22. [PR #28](https://github.com/Riyu-D1/HOMEos/pull/28) `devin/1797005600-dedupe-adapter-health` — deduplicate adapter health activity.
23. [PR #29](https://github.com/Riyu-D1/HOMEos/pull/29) `devin/1797006200-ci-trigger-cost` — reduce duplicate macOS CI triggers.
24. [PR #30](https://github.com/Riyu-D1/HOMEos/pull/30) `devin/1797006900-ipa-validation-output` — harden IPA signature validation.
25. [PR #31](https://github.com/Riyu-D1/HOMEos/pull/31) `devin/1797007300-foreground-start-retry` — retry offline foreground adapter starts.
26. [PR #32](https://github.com/Riyu-D1/HOMEos/pull/32) `devin/1797008500-tapo-network-recovery` — reset Tapo sessions after transport failures.
27. [PR #33](https://github.com/Riyu-D1/HOMEos/pull/33) `devin/1797008700-stop-auth-polling` — pause adapter polling for reauthentication.

Additional pushed branches not in the PR stack:

- `devin/1797008900-bound-event-streams` — final implementation tip, one commit ahead of PR #33 plus this handoff docs commit; bounds live event-stream buffering. No PR was opened because the user explicitly stopped new PRs.
- `devin/1797007800-tapo-offline-recovery-test` — stale duplicate exploratory branch fully contained in PR #31; pushed only because the user asked for every branch to be pushed. It can be deleted after confirming PR #31.

Before continuing, run `git fetch --all --prune`, inspect current review/CI state, and preserve this dependency order. Do not treat `main` as containing the Ring/CLI/frontend-contract/IPA/refinement work until the PRs actually merge.
