# HOMEos

Native smart-home controller for an iPad mini 4 running iPadOS 15: a SwiftUI product shell over a direct-control backend core, with no server or bridge.

This repository contains the backend/core Swift package (`HomeCore`), the app-side model package (`HomeAppCore`), the iPad app itself (a SwiftUI dashboard/shell plus an advanced diagnostics surface), integration research, architecture documentation, the `homecore-cli` validation harness, fixtures, scripts, and progress logs. The app boots the live product shell by default: a capability-driven device dashboard with room grouping, favourites, activity timeline, integration management, sensitive-command confirmations, and the Ask HOMEos command bar. The original plain diagnostics controller remains available behind **Settings → Advanced → Diagnostics** for backend validation. Physical iPad mini 4/TrollStore validation has not yet been performed; see `docs/progress.md` for the honest verification log.

The original product brief is preserved in `docs/brief/`.

## Xcode app project

`HOMEos.xcodeproj` is generated with XcodeGen from `project.yml` and is committed so normal builds and CI do not need XcodeGen installed. The `HOMEos` target is an iPad-only SwiftUI app with iOS/iPadOS 15.0 as its deployment target. It depends on the local `HomeCore`/`HomeAppCore` Swift packages in this repository. The app source in `App/` implements the product shell (`App/Shell/`, `App/DeviceDetail/`, `App/Activity/`, `App/AskHome/`, `App/Integrations/`, `App/Settings/`), the design-system foundations (`App/DesignSystem/`), and the diagnostics surface (`App/Diagnostics/`). Launching with the `--sample-ui` argument swaps the live dashboard for a deterministic read-only sample snapshot used by UI tests and layout validation; the real backend still runs underneath and diagnostics remains live.

To open or run the app locally:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
open HOMEos.xcodeproj
```

Select an iPad simulator or an iPad device. Simulator builds embed the minimal simulator `application-identifier` entitlement through the linker; device builds use `App/Resources/TrollStoreEntitlements.plist` when signed. The project intentionally uses manual signing with no development team.

If `project.yml` changes, regenerate and commit the project with XcodeGen:

```bash
XCODEGEN_BIN="$(scripts/install-xcodegen.sh)"
"$XCODEGEN_BIN" generate --spec project.yml --project .
git add project.yml HOMEos.xcodeproj
```

`install-xcodegen.sh` downloads the pinned, hash-verified XcodeGen release used by CI into the ignored `build/` directory.

The app icon is original generated artwork. It can be regenerated with:

```bash
swift scripts/render-app-icon.swift
```

## Verification commands

Use the full Xcode developer directory when the machine's default command-line tools selection does not point at Xcode:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

Core package checks:

```bash
swift build
swift test
# Compatibility fallback for machines with broken xcode-select state:
./scripts/test-local.sh
```

Incremental Xcode builds (DerivedData remains under `build/`):

```bash
xcodebuild build \
  -project HOMEos.xcodeproj \
  -scheme HOMEos \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/xcode-simulator/DerivedData \
  CODE_SIGNING_ALLOWED=NO

xcodebuild build \
  -project HOMEos.xcodeproj \
  -scheme HOMEos \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/xcode-device/DerivedData \
  CODE_SIGNING_ALLOWED=NO
```

UI tests, choosing an iPad simulator dynamically. `scripts/select-ipad-simulator.py` prefers the exact iPad mini 5 device type (the same 1024×768 point size as the iPad mini 4 target) on the newest available runtime, creating a `HOMEos iPad mini 5 size` simulator if none exists, and falls back to any available iPad only when that type is unavailable:

```bash
xcodebuild test \
  -project HOMEos.xcodeproj \
  -scheme HOMEos \
  -destination "platform=iOS Simulator,id=$(python3 scripts/select-ipad-simulator.py)" \
  -derivedDataPath build/xcode-ui-test/DerivedData
```

Visual-review captures are explicitly opt-in and are not part of the ordinary `HOMEos` UI-test scheme. The capture harness uses the deterministic read-only sample shell, the dedicated `HOMEosVisualScreenshots` scheme, and device-level appearance/accessibility overrides. It validates that every expected test passed and that the exported PNG names, counts, exact dimensions and orientations match the deterministic matrix before reporting success:

```bash
./scripts/capture-visual-screenshots.sh                  # full matrix
./scripts/capture-visual-screenshots.sh landscape-dark   # selected pass(es)
```

Review artifacts are written under ignored `build/visual-screenshots/artifacts/` and logs under `build/visual-screenshots/logs/`. They are local simulator review evidence, not committed baselines and not physical iPad mini 4 validation.

End-to-end scripts:

```bash
./scripts/test-ios-simulator.sh
./scripts/build-unsigned-ipa.sh
```

`test-ios-simulator.sh` builds the app for a simulator, installs it, launches it with `--self-test-and-exit`, and requires the exact `HOMEOS_SIMULATOR_TEST: PASS` result in `Documents/self-test-result.txt`.

`build-unsigned-ipa.sh` writes `build/unsigned-ipa/HOMEos-unsigned.ipa`. “Unsigned” here means no Apple signing identity or provisioning profile; the app is ad-hoc/fake signed with the minimal TrollStore keychain and multicast entitlements required at runtime. Exact installation steps are in `docs/trollstore-debug-install.md`.

## Live-account capture harness

For real-account adapter validation, run `homecore-cli` with `HOMECORE_CAPTURE_DIR` pointing outside the repository, for example:

```bash
HOMECORE_CAPTURE_DIR="$HOME/homeos-captures/hive" swift run homecore-cli list hive --json
```

The CLI writes `http-capture.jsonl` through a sanitizing recorder that removes credentials, tokens, emails, stable identifiers, serials, locations and binary media before disk write and applies user-only macOS permissions. Captures are diagnostic evidence, not committed fixtures: review them manually before extracting smaller licensed/synthetic fixture cases, and never commit the capture directory. Capture writes fail closed: if evidence cannot be written, the CLI command fails rather than silently discarding it.
