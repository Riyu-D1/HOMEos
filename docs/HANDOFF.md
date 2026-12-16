# HOMEos handoff

Last updated: 2026-12-16

This repository is the complete handoff source for the next session. Do not rely on local files outside the repo. The user's product constraints remain authoritative: native Swift only, iPad mini 4/A8/2 GB RAM, iPadOS 15 deployment target, no server or bridge, no web-view UI.

## Current state — 2026-12-16 feature pass (PRs #90–#94)

Labels: **drafted** = researched/designed only; **implemented** = merged or in a PR with unit/fixture tests; **verified live** = exercised read-only against the owner's real accounts/devices; **verified on iPad** = exercised on the physical iPad mini 4. Nothing is verified on iPad yet.

- `main` is `b263293`. Open PRs from this pass, one per phase, none merged:
  - #90 `kiro/tapo-l900-zombie-strip`: brightness/HSV/colour-temperature writes restate `device_on:true` when the cached state says the light is on (python-kasa PR #1680 root cause), and omit it when off. Payload unit test.
  - #91 `kiro/tapo-tpap`: TPAP transport (SPAKE2+ P-256 via the pinned BigInt, AES-128-CCM over CommonCrypto), ported from the MIT mihai-dinculescu/tapo client. Discovery `encrypt_type: TPAP` + `tpap` object selects it; manual-host probing asks `login/discover` first. Fail-closed: PAKE type 2 only, no TLS mode, no setup default passcode, unknown suites/transforms refused, `-2203`/`-2101` are authentication errors with no retry. RFC 9383 + CCM known-answer vectors and a fixture verifier device. P-256 code is not constant-time (documented).
  - #92 `kiro/auto-onboarding`: a device the controller has never seen raises a persisted `deviceAdded` activity event; Tapo device types HOMEos can't control are listed as inert placeholders with an honest reason (no credentials sent). Sample UI test + screenshots `08-landscape-light-…`/`03-portrait-light-new-unsupported-device-detail`.
  - #93 `kiro/ring-live-view`: Ring live view + hold-to-talk over Ring's own signalling with stasel/WebRTC `159.0.0` in the app target. One call at a time, stops on background or leaving the detail. Feature flag `RingLiveViewFeature` defaults ON; `homeos.feature.ringLiveView=false` or `--disable-ring-live-view` turns it off. Protocol tests against a fixture socket/peer; simulator smoke test passes with the framework embedded.
  - #94 (this handoff).
- CI: #91's first run failed in the unrelated `testDeviceDetailAutomationReadOnlySampleAlert` UI test (60 s wait timeout) and was re-run. Check `gh pr checks` for each PR before merging.
- Artefacts (local, ignored), built from a local merge of #90–#93 on `main`: `build/unsigned-ipa/HOMEos-unsigned.ipa` (11.5 MB, up from 4.9 MB because of the embedded WebRTC.framework; the script now ad-hoc signs nested frameworks and runs `codesign --verify --deep --strict`). Full 14-pass/36-PNG simulator capture matrix under `build/visual-screenshots/artifacts/`. Rebuild after merging.
- Not done: Hive/Ring mappers still omit unknown product shapes (only Tapo lists unsupported types); TPAP over TLS (`tls:1`, cameras/hubs) and `passwd_id` 5 (sha256-crypt) are refused; the WebRTC third-party notice audit (BoringSSL, libsrtp, Opus, …) in `docs/licenses.md` §2 is still open, which matters only for distribution beyond this personal TrollStore build.

| Area | Feature | Status |
| --- | --- | --- |
| Shell | Apple Home–style shell, sidebar, dashboard, favourites, activity, settings, accessibility/contrast variants | implemented (simulator screenshots) |
| Shell | Kiosk idle timer + ambient display (#84) | implemented |
| AI | Ask Home with confirmation binding, provider-independent restore (#87) | implemented |
| Tapo | Discovery, inventory, KLAP v2 state read | verified live (2026-12-13) |
| Tapo | On/off, brightness, colour, effects | implemented; one supervised live L900 brightness write on 2026-12-13 |
| Tapo | L900 zombie-strip `device_on` fix (#90) | implemented, not live-verified |
| Tapo | TPAP login with auto-detect, fail-closed (#91) | implemented (fixture handshakes only; owner devices currently answer KLAP) |
| Tapo | Schedules/timers/away backend + detail UI | implemented, not live-verified |
| Tapo | Fail-closed authentication (#88) | implemented |
| Hive | Sign-in, inventory, schedule reads | verified live |
| Hive | Heating mode/target/boost controls | implemented, not live-verified (writes need owner approval) |
| Hive | Holiday backend | implemented; holiday UI still to audit |
| Hive | Schedule editing UI (#83) | implemented |
| Ring | Sign-in (password/2FA/refresh token), inventory | verified live |
| Ring | Snapshots, event history, media surfaces (#79) | implemented |
| Ring | Push hardening spike (#86) | implemented (protocol tests only) |
| Ring | WebRTC live view / push-to-talk (#93) | implemented (protocol tests + simulator build); **no live stream yet, needs owner approval** |
| All | New-device auto-onboarding, capability-driven tiles, honest unsupported fallback (#92) | implemented (Tapo placeholders; Hive/Ring unknown shapes still omitted) |
| All | Anything on the physical iPad mini 4 / iPadOS 15.8 | **not verified on iPad** |

### TrollStore install (from `docs/trollstore-debug-install.md`)

1. On the Mac, run `git checkout main && git pull` after merging the PRs you want, then `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` and `./scripts/build-unsigned-ipa.sh`. The output is `build/unsigned-ipa/HOMEos-unsigned.ipa`, ad-hoc signed with `App/Resources/TrollStoreEntitlements.plist` (Keychain + local-network multicast).
2. Copy the IPA to the iPad. Either AirDrop it and choose **TrollStore**, or save it to Files/iCloud Drive, open TrollStore, tap **+**, and import it from Files.
3. Open **HOMEos**. It starts in the live shell with an empty dashboard and does not scan or contact any cloud until an integration exists.
4. In **Integrations**, add Tapo, Hive and Ring and sign in from each one (credentials and 2FA are typed on the iPad and stored in Keychain). Accept the local-network prompt when Tapo discovery first runs.
5. Run the foreground stability check in section 5 of the guide: Auto-Lock off; record the counters in Settings → Advanced → Diagnostics at 0 min, 30 min and hourly; toggle Wi-Fi off and on; force-quit and relaunch; background and foreground the app.
6. Do not perform real control (writes) until you decide to. Section 4 of the guide lists what counts as safe exploration.

## Validation commands

Exactly as `AGENTS.md` records them. Use the full Xcode developer directory when the machine's default command-line tools selection does not point at Xcode:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

Core package:

```bash
swift build
swift test
# Compatibility fallback only, for machines whose xcode-select/licence state
# breaks plain SwiftPM testing:
./scripts/test-local.sh
```

Notes:

- Tests use Swift Testing (`import Testing`), not XCTest, except the `HOMEosUITests` XCUI bundle. Swift Testing is test-only and does not affect the iOS 15 runtime target.
- Hive Cognito/SRP tests are slow in unoptimised debug builds (pure-Swift BigInt modular exponentiation). Several seconds per authentication-path test is expected, not a hang.
- Use incremental builds; keep Xcode DerivedData under `build/`.

Xcode app project:

- `HOMEos.xcodeproj` is generated from `project.yml` with XcodeGen and committed; do not hand-edit it. After changing `project.yml`, install the pinned generator with `XCODEGEN_BIN="$(scripts/install-xcodegen.sh)"`, run `"$XCODEGEN_BIN" generate --spec project.yml --project .`, and commit both the spec and regenerated project.
- Source roots use Xcode 16 synchronized folders: adding/removing ordinary source files under `App/`, `HOMEosTests/` or `HOMEosUITests/` should not change the project; regenerate only when target structure, build settings, source-root configuration or `project.yml` itself changes.

Incremental app build:

```bash
xcodebuild build -project HOMEos.xcodeproj -scheme HOMEos \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/xcode-simulator/DerivedData CODE_SIGNING_ALLOWED=NO
```

UI tests on a dynamically selected iPad simulator:

```bash
xcodebuild test -project HOMEos.xcodeproj -scheme HOMEos \
  -destination "platform=iOS Simulator,id=$(python3 scripts/select-ipad-simulator.py)" \
  -derivedDataPath build/xcode-ui-test/DerivedData
```

`scripts/select-ipad-simulator.py` prefers the exact iPad mini 5 device type — the same 1024×768 point size as the iPad mini 4 target — on the newest available iOS runtime, creates a `HOMEos iPad mini 5 size` simulator when none exists, and falls back to any available iPad only when that exact-size type is unavailable.

Opt-in visual-review capture matrix:

```bash
./scripts/capture-visual-screenshots.sh                  # full 14-pass/36-PNG matrix
./scripts/capture-visual-screenshots.sh landscape-dark   # selected pass(es)
```

The capture matrix uses the dedicated `HOMEosVisualScreenshots` scheme and deterministic read-only sample shell; the ordinary `HOMEos` scheme skips it. Review artifacts and logs stay under ignored `build/visual-screenshots/`. They are local simulator evidence, not committed baselines or physical-device validation.

End-to-end scripts:

```bash
./scripts/test-ios-simulator.sh   # must print the exact HOMEOS_SIMULATOR_TEST: PASS result
./scripts/build-unsigned-ipa.sh   # output belongs at build/unsigned-ipa/HOMEos-unsigned.ipa
```

The simulator smoke test builds the app, verifies the linker-embedded entitlement section, installs on the selected simulator, launches with `--self-test-and-exit` (backend startup plus Keychain/Security checks) and requires the exact PASS result in `Documents/self-test-result.txt`. Regenerate the app icon with `swift scripts/render-app-icon.swift` only when its drawing intentionally changes.

### Validation warnings that still apply

- **No iPadOS 15 simulator runtime exists** in current Xcode images (the cloud/CI image offers iOS 26.x/27.0 runtimes). Those runtimes execute an iOS-15-targeted build but cannot validate iOS 15 runtime behaviour, SF Symbols 3 rendering, or era-correct UIKit/SwiftUI backing behaviour.
- **Physical iPadOS 15.8 validation remains owner-hardware-dependent**: only the user's iPad mini 4 with TrollStore can close the runtime, entitlement, local-network permission, memory/thermal/battery, performance-budget and real-control gates. The procedure is `docs/trollstore-debug-install.md`.
- macOS/Xcode are required for Keychain/Security framework behaviour, iOS builds and IPA packaging. Plain Linux is not a supported verification target (Apple-only crypto/frameworks).

## Next concrete steps, in order

1. Merge #90–#94 once each is green, rebuild the IPA and install it via TrollStore. Check the pill-slider pan (#83) on iOS 15.
2. Owner-run real-mode sign-in check for Tapo/Hive/Ring on the iPad.
3. With owner approval: first Ring live-view test on one camera (Start, video, hold-to-talk, Stop, background). Record time-to-first-frame, memory, thermal state and echo per `docs/research-notes/ring-webrtc.md` §5.5. If Ring's answer is rejected or video uses software decode, turn the flag off.
4. With owner approval: one supervised L900 brightness/colour write to confirm the #90 fix keeps the strip lit.
5. Hive holiday UI/mode/boost truthfulness audit.
6. Extend the unsupported-device fallback to Hive/Ring mappers; TPAP TLS mode for cameras/hubs if needed.
7. Do not turn Tapo Third-Party Compatibility off until #91 has been verified against a real device in TPAP mode.

## User-action blockers

These are not tasks a session can complete unilaterally:

1. Type real Tapo/Hive/Ring credentials directly into interactive terminal prompts or the app's sign-in fields when asked. Never send credentials in chat. SMS/2FA codes must also be typed when requested.
2. Install the unsigned IPA through TrollStore on the physical iPad mini 4 and keep it foregrounded for stability/memory/reconnect measurements per the install guide.
3. If a local Mac blocks xcodebuild with licence exit 69, accept the Xcode licence (`sudo xcodebuild -license`); `./scripts/test-local.sh` remains the SwiftPM-testing workaround meanwhile.

## Historical record

The pre-frontend handoff evidence (cloud-orientation corrections, the 58-to-195-test backend growth record, the unmerged-stack era when `main` sat at `94ad0c2`, machine-specific Xcode licence failures, CI billing history) is superseded by the state above. It remains available in git history; `docs/progress.md` keeps the distilled verification log, including the preserved 2026-12-11 backend definition-of-done audit and the 2026-12-13 live Tapo CLI verification. Treat machine-specific failure claims older than this handoff as historical unless reproduced again.

## Standing decisions that still constrain all work

1. No server or bridge of any kind; currently unavailable ecosystem features (Ring realtime push/live view) are exposed honestly as degraded/unsupported even though the spike permits later experimental validation of foreground alerts and endpoint-native live view.
2. Credentials never belong in SQLite, files, logs or repo content; they live behind `CredentialStore`/Keychain. AI providers receive only redacted snapshots with opaque per-request device references. Provider API keys are Keychain-only, and user-configured AI endpoints must be complete HTTPS URLs without embedded credentials.
3. Capability-first truthfulness: controls come from reported capabilities; polling-derived/stale/unreachable state is never presented as realtime; unsupported Hive/Ring/Tapo product shapes are omitted rather than misrepresented.
4. iOS/iPadOS 15.0 deployment target; GRDB `7.12.1` and BigInt `6.0.1` exact pins; no iOS 16+ API unless guarded with a real iOS 15 fallback.
5. Sensitive commands (thermostat/hot-water/boost/Heat-on-Demand/siren) and AI multi/sensitive proposals always require explicit user confirmation bound to the exact stored command list.
6. The single backend write path in the app is `HomeStore`; views never touch adapters, persistence, credentials or provider objects directly.
