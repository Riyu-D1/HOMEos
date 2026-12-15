# HOMEos handoff

Last updated: 2026-12-15

This repository is the complete handoff source for the next session. Do not rely on local files outside the repo. The user's product constraints remain authoritative: native Swift only, iPad mini 4/A8/2 GB RAM, iPadOS 15 deployment target, no server or bridge, no web-view UI.

## Current state — 2026-12-15 recovery baseline

- `main` is `8fe8cd5` (PR #79, truthful Ring camera media surfaces). The live-inventory, parity-matrix, Hive holiday backend, Tapo automation backend/UI, Ring WebRTC/push feasibility spike, visual-screenshot harness, UI-test hardening and Ring media PRs #70–#82 are merged. CI on `main` was green at `7e551ee` after #82; the fresh `main` run for #79 was still in progress when this recovery note was written, so do not treat it as completed evidence yet.
- Open work at recovery time:
  - PR #84 `devin/kiosk-mode` (`aab948d`, two commits) was green before #79 merged and is now merge-dirty. Its worktree contained an interrupted merge of `main` with unresolved conflicts in `App/Shell/ShellRootView.swift` and `HOMEosUITests/HOMEosUITests.swift`; no independent uncommitted kiosk feature work was present beyond that merge state.
  - PR #83 `devin/hive-schedule-ui` (`b6110cf`) is merge-dirty and has one CI failure in `HOMEosUITests.testPillSliderVerticalPanScrollsWhileHorizontalDragStillCommits`: after the vertical drag the brightness pill frame stayed at minY 516.5 instead of scrolling at least 20 points. A local uncommitted polling-only edit exists in that worktree, but it is **not yet accepted as a fix** because the CI evidence suggests the scroll may never have started rather than merely finishing late.
  - `devin/ring-webrtc-spike` has uncommitted, isolated-test-passing Ring push hardening (header-parameter parsing, both upstream checkin shapes, multi-record aesgcm, exact-stride truncation rejection). This is worth preserving as a small follow-up branch/PR.
  - `devin/parity-tapo` has an untracked 537-line detailed Tapo research draft. It is **not redundant** with merged `docs/parity/tapo.md`: it includes missing owner-important evidence about the L900 “zombie strip” risk, TPAP future-proofing and hard-coded credential-fallback security concerns. Mine it before discarding anything.
  - `devin/ask-restore-provider-independent` has an uncommitted provider-independent pending-AI-confirmation restoration fix. It is plausible and tested only by inspection so far, but it is outside the immediate Tapo/Hive/Ring parity critical path.
- Live inventory truth (`docs/inventory.md`): Hive has one heating zone and **no hot-water product**; Ring has three video devices plus a Chime Pro, **no alarm base station/modes** and **no floodlight-capable device**; Tapo has L530/L900/P100. Hive sign-in/inventory/schedule reads and Ring sign-in/inventory reads are verified live. Tapo LAN control verification remains limited to the 2026-12-13 supervised window; current Tapo reachability is unresolved. No live writes are allowed without explicit owner approval.
- Parity implementation truth: Tapo device-local schedule/timer/away backend and detail UI are merged but not live-verified. Hive holiday **backend** is merged; schedule editing UI is PR #83; holiday UI and any remaining mode/boost polish must be audited rather than assumed. Ring snapshots/history/media surfaces are merged in #79, but live WebRTC/two-way talk is only compile/protocol evidence, not product implementation. New-device auto-onboarding with capability-driven tiles is not yet implemented.
- Ring feasibility has changed from the older categorical claim: `docs/research-notes/ring-webrtc.md` supports **conditional foreground feasibility** for endpoint-native WebRTC live view/two-way talk through Ring's own signalling with no HOMEos server. It still requires experimental implementation, packaging validation, physical iPad validation, live-device interoperability evidence and explicit truthfulness about foreground-only alerts.
- Nothing is `verified on iPad`. No physical iPad mini 4/TrollStore install has occurred. Runtime iPadOS 15.8 behaviour, local-network permission, Keychain entitlements, memory/thermal/battery behaviour, WebRTC performance and real control from the iPad all remain unverified.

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

1. Stabilise the two open branches without weakening coverage: rebase #84 kiosk-mode on current `main`, resolve the Ring-media conflicts, diagnose the #83 pill/scroll failure at its root cause, then rebase #83 and get both PRs green.
2. Preserve and mine the recovered work: move the Ring push hardening onto a current-main branch, integrate the important missing Tapo evidence into `docs/parity/tapo.md`, and decide whether the provider-independent AI-confirmation restoration patch deserves a small separate PR after the parity critical path.
3. Close P0 implementation gaps in small PRs: Hive schedule editing plus holiday UI/mode/boost truthfulness; Tapo lighting/effects/automation correctness, credential-fallback security and new-device onboarding; Ring truthful three-camera media/history plus an experimental endpoint-native WebRTC live-view/two-way-talk implementation gate.
4. Re-run read-only live validation only when the owner is available to type credentials. Do not perform any live write sequence without explicit terminal approval for that exact sequence.
5. Definition of done for this run: green PRs, locally built `build/unsigned-ipa/HOMEos-unsigned.ipa`, landscape and portrait simulator screenshots using `scripts/select-ipad-simulator.py`/`scripts/capture-visual-screenshots.sh`, and this handoff updated with drafted/implemented/verified-live/verified-on-iPad labels. Physical validation on the owner's iPad mini 4 through `docs/trollstore-debug-install.md` remains a user-action blocker.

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
