# HOMEos

Native smart-home controller core and diagnostics app for an iPad mini 4 running iPadOS 15.

This repository contains the backend/core Swift package, integration research, architecture documentation, the `homecore-cli` validation harness, an unsigned TrollStore diagnostics app, fixtures, scripts, and progress logs. The product UI is intentionally out of scope for this phase; the SwiftUI app shell is only a lifecycle owner and host for the native diagnostics controller used to exercise backend login, device control, events, packaging, startup, Keychain and Security.framework behaviour.

The original product brief is preserved in `docs/brief/`.

## Xcode app project

`HOMEos.xcodeproj` is generated with XcodeGen from `project.yml` and is committed so normal builds and CI do not need XcodeGen installed. The `HOMEos` target is an iPad-only SwiftUI app with iOS/iPadOS 15.0 as its deployment target. It depends on the local `HomeCore` Swift package in this repository and hosts the diagnostics UI in `App/`.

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

UI tests, choosing an available iPad simulator dynamically:

```bash
xcodebuild test \
  -project HOMEos.xcodeproj \
  -scheme HOMEos \
  -destination "platform=iOS Simulator,id=$(python3 scripts/select-ipad-simulator.py)" \
  -derivedDataPath build/xcode-ui-test/DerivedData
```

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
