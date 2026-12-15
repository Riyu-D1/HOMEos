# HOMEos handoff

Last updated: 2026-12-14

This repository is the complete handoff source for the next session. Do not rely on local files outside the repo. The user's product constraints remain authoritative: native Swift only, iPad mini 4/A8/2 GB RAM, iPadOS 15 deployment target, no server or bridge, no web-view UI.

## Current state — 2026-12-14

- `main` is `c177a5b` (merge of PR #69, a documentation-only handoff update). Product code through #68 is in: the backend stack, the backend refinements (#39–#47) and the frontend shell implementation/accessibility polish (#48–#68). A few numbers were closed as superseded duplicates rather than merged directly (#34/#55/#59 superseded by #35/#56/#60); no open pre-frontend work remains. GitHub Actions CI passed on `main` at the #68 product-code head (the `macos-build-test-ios` job: generated-project drift check, `swift build`, `swift test`, iPad-simulator `xcodebuild test`, unsigned IPA build, simulator smoke test).
- **The app is now the product shell, not a diagnostics host.** It boots the live SwiftUI dashboard (sidebar navigation, room-grouped device grid, favourites, summary capsules, activity timeline, integrations management, settings, floating Ask HOMEos bar, device detail sheets) over the single `HomeStore`/`HomeController` write path. The plain diagnostics controller remains behind **Settings → Advanced → Diagnostics** and as the startup-failure fallback. Launching with `--sample-ui` selects the deterministic read-only sample presentation used by UI tests; production installs never do.
- **Not merged / not verified, do not overclaim:**
  - The F9 visual-review/screenshot harness is implemented and locally simulator-verified on `devin/f9-visual-screenshots` but is not yet merged to `main`; its captures are review evidence only, not owner visual signoff or physical-device validation.
  - No physical iPad mini 4/TrollStore installation has ever been performed. Runtime Swift-library compatibility, real iPadOS 15.8 behaviour, local-network permission, Keychain entitlements, memory/thermal/battery behaviour and actual device control from the iPad are all unverified.
  - Live-account validation is still narrow: Tapo LAN discovery/list plus P100 power/L900 brightness verified from the macOS CLI on 2026-12-13; Hive positive login/device state and Ring positive account/device behaviour remain fixture-only. No AI provider has been contacted with a real key.
- Frontend milestone detail with per-PR verification evidence is in `docs/progress.md` (“Frontend shell milestones”). Architecture layering (HomeCore/HomeAppCore/shell responsibilities, single write path, sample-mode truthfulness, AI flow) is in `docs/architecture.md` section 14A. The backend/UI boundary remains `docs/frontend-contract.md`; visual/interaction authority is `docs/design/design-system.md`.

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
./scripts/capture-visual-screenshots.sh                  # full 14-pass/34-PNG matrix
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

1. Review and merge the F9 visual-review/screenshot harness branch; do not claim it as mainline until merged. Use its captures for human visual review, but do not treat them as physical-device validation.
2. Physical validation on the owner's iPad mini 4 through TrollStore per `docs/trollstore-debug-install.md`: first-launch shell behaviour, local-network permission timing, sign-in restoration, safe-control confirmation, foreground soak with diagnostics memory/battery/thermal counters, Wi-Fi drop/recovery, foreground/background recovery, plus the design-system section-14 hardware gates (SF Symbols, composited contrast, AX sizes, VoiceOver, A8 performance budgets).
3. Live-account validation: valid Hive login/SMS/remembered-device/Beekeeper behaviour and valid Ring login/device/history behaviour through `homecore-cli` (credentials typed into interactive terminal prompts only, never chat), then the same through the app UI after physical install. Use `HOMECORE_CAPTURE_DIR` outside the repository for sanitized diagnostic captures.
4. Broader Tapo live coverage beyond the narrow verified paths: colour/light-effect writes, energy metering, hub/child/TRV behaviour, device churn/IP changes, iPad-local UDP discovery.
5. Only after live validation, consider the deliberately deferred ecosystem work listed in `docs/progress.md` (Hive Sense/siren/actions, experimental foreground-only Ring alerts/live view after the WebRTC spike's validation gate, Tapo legacy XOR/camera transport). Dependable background Ring realtime remains impossible without Ring sending APNs to HOMEos.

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
