# HOMEos handoff

Last updated: 2026-12-27

This repository is the complete handoff source for the next session. Do not rely on local files outside the repo. The user's product constraints remain authoritative: native Swift only, iPad mini 4/A8/2 GB RAM, iPadOS 15 deployment target, no server or bridge, no web-view UI.

## Second ship-ready pass (2026-12-27)

Same branch. Ring live view now waits for decoded frames before calling the picture Live, rebinds renderers if frames stall, fails after eight seconds with no picture, tears the peer down before releasing the audio session, and adopts a Ring `session_id` even if SDP arrives first. ICE `.disconnected` is treated as a recoverable blip; only a terminal ICE failure ends the call. Restart and no-picture teardown cannot deactivate audio or overwrite a `.failed` state after a newer start. Signalling logs record the method only. Live-view Start / Stop / Talk sit above the picture so they stay on screen in the 1024×768 sheet. Two-way talk still waits for `camera_connected` before unmuting the camera speaker. End-to-end encrypted cameras do not offer live view. Camera detail shows Ring disconnected and empty-battery copy.

Tapo light sheets show named colour swatches and Tapo effect names. Refresh reloads light-effect rules. Integration detail lists discovered Tapo addresses with manual ones. Hive tiles show remaining boost, and boost duration is capped at 360 minutes. Successful phone QR sign-in closes the iPad sheet.

Activity, sign-in and phone QR scrolls use immediate touches. Wallpaper footnotes sit on surface panels. Ambient wake returns to the dashboard and leaves an in-progress sign-in sheet open. Sample and encryption live-view copy no longer says the feature is still being assessed.

Verification on this pass: `swift test` passed 361 tests (286 HomeCore + 75 HomeAppCore). The HOMEos scheme passed 457 app tests and 23 UI tests on the iPad mini 5-size simulator, including `testSampleRingCameraDetailIsTruthfulWithoutFakeMedia`. `./scripts/capture-visual-screenshots.sh landscape-light landscape-dark portrait-light` exported 23 images. Dark captures measured corner luminance around 0.05–0.16. Camera live-view sheets show Start live view without clipping. `./scripts/build-unsigned-ipa.sh` produced `build/unsigned-ipa/HOMEos-unsigned.ipa` with TrollStore entitlements and embedded `WebRTC.framework`.

Physical iPadOS 15.8, live device writes, live Ring streaming, and QR sign-in from a real phone remain unverified.

## Ship-ready audit (2026-12-25)

Branch `cursor/ship-ready-audit-e83a` starts from `main` at `6bd78e0`. Main CI failed in `Run HomeCore tests` because `makeSeededController` waited only one second for fake-adapter devices while Hive SRP tests ran in parallel.

- Seed waits now allow eight seconds. Adapter registration no longer bumps listener generation twice.
- Tapo poll failures update health instead of being discarded. Hive polling does not report ready while cached heating state is stale.
- Ring offline cameras keep Ring's `alerts.connection` reason. Ring error text redacts the account username.
- Dark screenshot passes set simulator appearance to dark and fail if the capture is still light. Tile bodies open details on long-press without restoring the delayed context-menu recognizer. Phone QR sign-in stays in a waiting state until credentials are submitted.
- Light tiles still open their sheet on tap; power-only plugs stay tap-to-toggle.

Verification on this pass: `swift test` passed 360 tests. The HOMEos scheme passed 457 app tests and 23 UI tests on the iPad mini 5-size simulator. `./scripts/capture-visual-screenshots.sh landscape-light landscape-dark portrait-light` exported 23 images. Dark captures measured corner luminance around 0.07–0.13, so dark mode actually rendered dark. Landscape and portrait layouts showed no clipped labels or overlapping menus. `./scripts/build-unsigned-ipa.sh` produced `build/unsigned-ipa/HOMEos-unsigned.ipa` with TrollStore entitlements and embedded `WebRTC.framework`.

Physical iPadOS 15.8, live device writes and live Ring streaming remain unverified.

## iPadOS 15.8 hardware follow-up (2026-12-21)

The owner's TrollStore trial on the physical iPad mini 4 reported incomplete Tapo discovery, delayed tile/button taps, and clipped or overlapping UI. Branch `codex/ipados15-hardware-fixes` starts from `ca33233` on main.

- Manual Tapo refresh discovers and merges devices. Routine polling refreshes known sessions, with rediscovery every 60 seconds and two broadcast windows. Remembered IPv4 addresses receive UDP unicast probes and a read-only discovery fallback. Successful devices already persist their host metadata. The controller now restores those addresses and saves discovered/manual addresses in integration config, including addresses that did not authenticate. The Tapo detail screen can save an address before sign-in or save and discover when connected.
- Partial authentication errors remain visible by address through sign-in and ordinary polls. All successful devices stay in the inventory.
- Tile bodies no longer carry a context-menu recognizer. The icon still opens controls and offers the controls menu. Enclosing UIKit scroll views disable delayed content touches and the shell publishes pending command state synchronously after submission.
- The split controller prefers tiled columns, labels have room to wrap, integration actions appear inline and sign-in is presented from the shell even when detail navigation has pushed the list away.

Verification on an isolated 1024×768 iPad mini 5 simulator running iOS 26.3:

- 68 targeted Swift package tests passed, including persisted-host restoration, partial sign-in, manual merge and the rediscovery interval.
- 73 targeted app unit tests and seven UI tests passed, including sign-in from the integration detail screen.
- Three capture tests passed and exported 23 screenshots. The 18 landscape-light and portrait-light images were visually reviewed for clipping, keyboard clearance, the manual IP field, and navigation. The five dark-labelled captures rendered in light appearance, so dark-mode rendering is unverified.

The final implementation needs validation on the physical iPadOS 15.8 device. No live device control or live Ring streaming was performed during this pass.

## Previous state — 2026-12-20 wall panel

Branch `codex/mini-wall-panel` starts at PR #102 (`a1d9aff`) on `main` (`22d2217`). The PR against main includes that commit. Its H.264 preference, unmasked Metal renderer, simulator sample-buffer path and frame/buffer diagnostics are unchanged. The shared detail surface rounds only its background so it cannot mask the renderer.

### Implemented

- Room sections share grid tracks in dashboard order. The sidebar jumps to Favourites for rooms containing only favourites. Accessibility sizes use one column. Tile symbols still open detail, light bodies open controls, plug bodies toggle and long presses show the menu.
- Ask and the dashboard share one vertical stack. The bar owns its height and proposals scroll as a unit. The device sheet keeps Done accessible above its scroll view, moves the favourites note to the end and adds links between automation sections.
- The picker previews eight static light/dark palettes including Coast, Alpine and Rose. The screenshot harness sets a launch-only palette to avoid picking up saved preferences. See section 6 of `docs/licenses.md` for design references.
- Sign-in, integration health and actions, startup, settings and activity use shorter copy and clearer grouping. The phone QR protocol, kiosk dimming and backend command paths are unchanged.

### Verification

- `swift test` passed 356 tests. The HOMEos scheme passed 456 app tests and 22 UI tests on the iPad mini 5 simulator running iOS 26.3. The full scheme run preceded the last four-point portrait row spacing adjustment.
- After that adjustment, `./scripts/capture-visual-screenshots.sh landscape-light portrait-light landscape-dark` exported 22 images. Reviewed all three passes at 1024×768 or 768×1024 points. The initial room headings clear Ask and the complete Colour temperature control and automation links fit in the light sheet. The Ask screenshot shows focus without visible software keys. The UI test checks keyboard clearance separately.
- `./scripts/build-unsigned-ipa.sh` built `build/unsigned-ipa/HOMEos-unsigned.ipa` (11,628,843 bytes). ZIP integrity passed. The app declares iOS 15.0 and embeds WebRTC.

Only simulator and fixture evidence applies to this pass. No live device commands or Ring streams. Ask the owner in the terminal before either. Real Ring playback, QR handoff from a phone, physical iPadOS 15.8 layout and interaction, A8 frame rate, memory, thermal behaviour and long-running kiosk stability remain unverified.

## Previous state — 2026-12-18 ship polish

Labels: **drafted** = researched/designed only; **implemented** = in this branch with unit or simulator evidence; **verified live** = exercised read-only against the owner's real accounts/devices; **verified on iPad** = exercised on the physical iPad mini 4. Nothing is verified on iPad yet.

- Starting point: `main` at `22d2217` (PR #101 frame counters, no ticket text in logs).
- This branch polishes the Apple Home shell and fixes two frontend defects found in the iPad mini 5 simulator (1024×768 points): the Ask bar covered the last tile row, and Ring live view could connect with a black picture.
- Design references read, not copied: Nutlope/hallmark (MIT), heydamir/unslop (CC BY 4.0), elayadesign/ai-design-skills (MIT). Native Home dashboards inspected and not linked because they need iPadOS 17+: kuscholar/HomeViewPad, kochj23/HomekitControl. Recorded in `docs/licenses.md`.
- Simulator evidence is from an iPad mini 5-size device (2048×1536 pixels, 1024×768 points) on the newest runtime that still offers that device type. iOS 27.2 on this machine does not include the iPad mini 5 type; `scripts/select-ipad-simulator.py` now creates that size on the newest runtime that supports it instead of picking a newer, different-sized iPad.

### UI and frontend changes

- Dashboard tiles keep the icon at the top and sit the name and state on the bottom edge.
- Summary capsules lead with the status value. Empty-lights copy is “Plugs are not counted as lights.” A camera with no other reading says “Online” or “No recent status” instead of “Status only”.
- Wallpapers use the same three static stops on a gentle diagonal. The settings picker marks the selected swatch.
- The Ask bar uses `safeAreaInset`, so the last tile row scrolls clear of it in landscape and portrait. The previous bottom overlay drew the bar over that row.
- Light detail uses the lights accent for power, not the plug accent. Sign-in fields use the same radius and fill as the rest of the shell. Sample mode can show that form with `--sample-sign-in-preview`; submitting sends nothing.
- Sample mode shows the real live-view stage (“Not started”) for the doorbell. Start fails closed and does not open a Ring socket.

### Ring live view

**Implemented, not verified against a real stream.**

On 2026-12-17 a view-only doorbell test reached Live (keep-alives answered, Stop closed cleanly) with a black picture. Two code defects match that report:

1. The peer factory was created with a nil video encoder. WebRTC advertises receive codecs from that factory, so the offer could complete ICE with no H.264 payload. The factory now includes the default encoder and decoder, and the video transceiver prefers H.264, High profile `640029` first when the factory lists it.
2. The Metal view was masked with SwiftUI `clipShape`. Metal does not composite into that mask, so a decoded picture stays black. The device path no longer masks the view. The simulator path draws `CVPixelBuffer` frames with `AVSampleBufferDisplayLayer`, because `RTCMTLVideoView` stays black in the simulator even when frames decode. Renderers are rebound when the transceiver starts receiving. The five-second log line now includes `buffer=cvpixel` or `buffer=other`.

Still unverified without an owner-approved stream: whether Ring’s answer actually carries H.264 High, whether frames decode (`framesDecoded` versus `delivered`), whether the device Metal view shows them, and microphone/echo. Do not treat the simulator stage as proof of a picture. No live stream was opened for this change.

## Previous state — 2026-12-17 final pass (PRs #90–#100)

Labels: **drafted** = researched/designed only; **implemented** = merged or in a PR with unit/fixture tests; **verified live** = exercised read-only against the owner's real accounts/devices; **verified on iPad** = exercised on the physical iPad mini 4. Nothing is verified on iPad yet.

- Merged to `main`: #90 zombie strip, #91 TPAP, #92 auto-onboarding, #93 Ring live view, #94 handoff, #95 sign-in feedback fix, #96 QR phone sign-in.
- Final-pass PRs (merge when green): #97 light tiles open controls (plus CI determinism fixes: adapter streams subscribed before `registerAdapter` returns, scripted sign-in rejects by default, read-only alert tested through the delete confirmation, tile long press as a context menu), #98 Ring status + live-view diagnostics, #99 polish (wallpapers, no truncation, calmer copy, wake-to-app dimming), #100 this handoff. #98 needs #97's `HomeController` fix to pass `favouritesPersistSortedRawIDs…`; rebase it after #97 merges.
- Owner simulator findings (2026-12-17, read-only): all three Ring cameras are `alerts.connection=online`. One Stick Up Cam has an empty battery (`alerts.battery=lowest`); the other has motion detection off, which makes Ring refuse snapshots. The tiles said "Snapshot unavailable", which read as offline; #98 explains both cases. **Ring live view on the online doorbell is still failing, root cause not yet confirmed.** #98 adds secret-free logging (`subsystem com.riyud1.homeos`, category `ring`); the next step is one owner-approved live stream test while capturing that log.
- Wake-to-app: `docs/research-notes/wake-to-app.md`. The Lock Screen can't be skipped once the display sleeps; keep it awake (Auto-Lock Never + in-app idle timer), use Guided Access, and the ambient screen dims to 5%.
- IPA: rebuild from `main` after #97–#100 merge (`./scripts/build-unsigned-ipa.sh`); the last local build was 11.5 MB (WebRTC.framework embedded and ad-hoc signed).

| Area | Feature | Status |
| --- | --- | --- |
| Shell | Apple Home–style shell, sidebar, dashboard, favourites, activity, settings, accessibility/contrast variants | implemented (simulator screenshots) |
| Shell | Built-in wallpapers, no-truncation pass, calmer copy (#99) | implemented (simulator screenshots) |
| Shell | Light tiles open controls; plugs tap-to-toggle; long press → Show Controls (#97) | implemented |
| Shell | Kiosk idle timer + ambient display (#84), ambient dimming (#99) | implemented |
| AI | Ask Home with confirmation binding, provider-independent restore (#87) | implemented |
| Integrations | Sign-in progress/error feedback (#95) | implemented; Ring sign-in verified live in the simulator |
| Integrations | QR "Sign in with phone" (#96) | implemented, not exercised with a real phone |
| Tapo | Discovery, inventory, KLAP v2 state read | verified live |
| Tapo | On/off, brightness, colour, effects | implemented; one supervised live L900 brightness write on 2026-12-13 |
| Tapo | L900 zombie-strip `device_on` fix (#90) | implemented, not live-verified |
| Tapo | TPAP login with auto-detect, fail-closed (#91) | implemented (fixture handshakes only; owner devices answer KLAP) |
| Tapo | Schedules/timers/away backend + detail UI | implemented, not live-verified |
| Hive | Sign-in, inventory, schedule reads | verified live |
| Hive | Heating mode/target/boost controls, schedule editing (#83) | implemented, not live-verified (writes need owner approval) |
| Ring | Sign-in, inventory, snapshots | verified live (simulator, 2026-12-17) |
| Ring | Online-camera status for empty battery / snapshots blocked (#98) | implemented, mapping checked against live read-only fields |
| Ring | WebRTC live view / push-to-talk (#93, ship polish) | implemented; black-picture defects fixed in code (codec advertisement, unmasked renderer, simulator sample-buffer path). **Not verified against a real stream.** Frame log now includes `buffer=`. |
| All | New-device auto-onboarding (#92) | implemented (Tapo placeholders; Hive/Ring unknown shapes still omitted) |
| All | Anything on the physical iPad mini 4 / iPadOS 15.8 | **not verified on iPad** |

### Upload to the iPad (TrollStore)

1. After #97–#100 merge: `git checkout main && git pull`, `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`, `./scripts/build-unsigned-ipa.sh`. Output: `build/unsigned-ipa/HOMEos-unsigned.ipa`.
2. AirDrop the IPA to the iPad and choose **TrollStore**, or save it to Files and import it from TrollStore with **+**. Installing over the old build keeps data and Keychain sign-ins.
3. Open HOMEos, allow Local Network (Tapo) and Microphone (Ring talk) when asked. Sign in to Tapo, Hive and Ring under Integrations, on the iPad or with **Sign in with phone**.
4. For a wall panel, follow `docs/research-notes/wake-to-app.md` (Auto-Lock Never, no passcode, Guided Access, mains power).

### Needs the physical iPad to verify

iOS 15 runtime behaviour (simulators are iOS 26), WebRTC.framework loading under TrollStore, hardware H.264 decode, memory and thermals during live view, microphone/echo, local-network permission, QR phone sign-in from a real phone on the LAN, ambient dimming and Guided Access, SF Symbols 3 rendering, pill-slider pan on iOS 15, long-press context menu feel, and kiosk stability over hours.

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

1. With owner approval: one Ring live-view test on the doorbell while running `xcrun simctl spawn <sim> log stream --level info --predicate 'subsystem == "com.riyud1.homeos" AND category == "ring"'` (or Console.app on the iPad). Read `framesDecoded`, `delivered` and `buffer=`. `buffer=other` means the decoder did not hand over a `CVPixelBuffer`. A non-zero `delivered` with a black device picture means the Metal view is still not on screen.
2. Rebuild the IPA from this branch and install it on the iPad (`./scripts/build-unsigned-ipa.sh`).
3. Charge the empty Stick Up Cam; turn motion detection back on for the other if snapshots are wanted.
4. With owner approval: one supervised L900 brightness/colour write to confirm #90.
5. Physical iPad checks listed above.
6. Extend the unsupported-device fallback to Hive/Ring mappers; TPAP TLS mode if a camera/hub needs it.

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
