# HOMEos handoff

Last updated: 2026-12-16

This repository is the complete handoff source for the next session. Do not rely on local files outside the repo. The user's product constraints remain authoritative: native Swift only, iPad mini 4/A8/2 GB RAM, iPadOS 15 deployment target, no server or bridge, no web-view UI.

## Current state — 2026-12-16 ship-readiness pass

Labels: **drafted** = researched/designed only; **implemented** = merged or in a PR with unit/fixture tests; **verified live** = exercised read-only against the owner's real accounts/devices; **verified on iPad** = exercised on the physical iPad mini 4. Nothing is verified on iPad yet.

- `main` is `4ff23f2` (#84 kiosk mode merged on top of #70–#82 and #85–#87).
- Open PRs, all CI-green when this note was written:
  - #83 `devin/hive-schedule-ui`: Hive schedule editing UI, rebased on `main`, plus the pill-slider scroll fix. Root cause: the SwiftUI `DragGesture` on the pill (whether `.simultaneousGesture` or `.gesture`, at any minimum distance) owned every touch that started on the pill, so the detail `ScrollView` never panned. Proven by a diagnostic run: with the gesture removed, a pan that started on the pill scrolled 566.5 → 220; with it present, the pill did not move. The fix is `App/DeviceDetail/HorizontalPanReader.swift`, a UIKit pan installed on the enclosing scroll view. It begins only when `PillSliderModel.dragAxis` says horizontal (without the 8 pt dead zone, because UIKit can ask as early as a 3 pt translation), and the scroll view's pan waits for it to fail. The test is unchanged. Verified only on the iOS 26 simulator; iOS 15 needs a check on the iPad.
  - #88 `devin/tapo-fail-closed-auth`: removes the hard-coded Tapo credential fallbacks. Before this fix, KLAP tried the owner username + `kasaSetup` and the kasa/test/admin/blank defaults, and AES retried `test@tp-link.net`/`test`. There are now negative tests for both transports. This addresses the security concern from the `devin/parity-tapo` draft.
- Ship-readiness checks done in this pass:
  - iOS 16+ API: the 15.0 deployment target enforces availability at compile time and the build succeeds. There are no `#available(iOS 16+)` guards and no NavigationStack/NavigationSplitView usage (`.fontWeight` is used only on `Text`, which is iOS 13+).
  - Sample mode (`--sample-ui`): covered by the UI suite.
  - Real mode (no flags): launches to the dashboard and stays foregrounded through Integrations navigation on the simulator.
  - Opening the Tapo/Hive/Ring sign-in sheets in real mode: **not verified**. Two automation attempts did not reach the sign-in buttons (the add-integration `Menu` items were not found, and an element dump hung). Next step: an owner manual check, or a UI test that reads the real-mode Integrations identifiers first.
- Artefacts (local, ignored): `build/unsigned-ipa/HOMEos-unsigned.ipa` (4.9 MB, built from `4ff23f2`, so it does not contain #83/#88; rebuild after merging them). Landscape and portrait light/dark captures (13 PNGs, iPad mini 5–size simulator) are under `build/visual-screenshots/artifacts/`.
- Still to mine from the `devin/parity-tapo` untracked draft into `docs/parity/tapo.md`: the L900 “zombie strip” mitigation (include `device_on:true` in brightness/HSV/colour-temperature writes when the device is already on; P0 correctness, drafted) and TPAP future-proofing (drafted). Do not turn Tapo Third-Party Compatibility off before TPAP exists.

| Area | Feature | Status |
| --- | --- | --- |
| Shell | Apple Home–style shell, sidebar, dashboard, favourites, activity, settings, accessibility/contrast variants | implemented (simulator screenshots) |
| Shell | Kiosk idle timer + ambient display (#84) | implemented |
| AI | Ask Home with confirmation binding, provider-independent restore (#87) | implemented |
| Tapo | Discovery, inventory, KLAP v2 state read | verified live (2026-12-13) |
| Tapo | On/off, brightness, colour, effects | implemented; one supervised live L900 brightness write on 2026-12-13 |
| Tapo | Schedules/timers/away backend + detail UI | implemented, not live-verified |
| Tapo | Fail-closed authentication (#88) | implemented |
| Tapo | L900 zombie-strip mitigation, TPAP, onboarding | drafted |
| Hive | Sign-in, inventory, schedule reads | verified live |
| Hive | Heating mode/target/boost controls | implemented, not live-verified (writes need owner approval) |
| Hive | Holiday backend | implemented; holiday UI still to audit |
| Hive | Schedule editing UI (#83) | implemented |
| Ring | Sign-in (password/2FA/refresh token), inventory | verified live |
| Ring | Snapshots, event history, media surfaces (#79) | implemented |
| Ring | Push hardening spike (#86) | implemented (protocol tests only) |
| Ring | WebRTC live view / two-way talk | drafted (`docs/research-notes/ring-webrtc.md`), not started |
| All | New-device auto-onboarding with capability-driven tiles | not started |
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

1. Merge #83 and #88 when you're satisfied, then rebuild the IPA and install it via TrollStore (above). Close the iOS 15 check of the pill slider pan on the iPad.
2. Owner-run real-mode sign-in check for Tapo/Hive/Ring on the iPad, which closes the automation gap noted above.
3. Tapo P0 correctness: L900 zombie-strip `device_on` mitigation; then fold the remaining parity-tapo draft evidence into `docs/parity/tapo.md`.
4. Hive holiday UI/mode/boost truthfulness audit.
5. Ring endpoint-native WebRTC live view / two-way talk, following `docs/research-notes/ring-webrtc.md` (experimental, foreground-only).
6. New-device auto-onboarding with capability-driven tiles.
7. TPAP transport for Tapo, before TP-Link's compatibility switch becomes a hard dependency.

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
