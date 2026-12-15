# HOMEos agent notes

## Build and test

- Normal core build: `swift build`
- Normal core test: `swift test`
- `./scripts/test-local.sh` is the compatibility fallback for machines where `xcode-select`/licence state breaks plain SwiftPM testing.
- Tests use Swift Testing (`import Testing`), not XCTest. Swift Testing is test-only and does not affect the iOS 15 runtime target.
- Use incremental builds; clean builds are rarely needed. Keep Xcode DerivedData under `build/`.
- When the machine's default developer directory is not Xcode, prefix local Xcode commands with `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.
- Hive Cognito/SRP tests are slow in unoptimised debug builds because pure-Swift BigInt modular exponentiation is expensive. Several seconds per authentication-path test is expected, not a hang.

## Xcode app project

- `HOMEos.xcodeproj` is generated from `project.yml` with XcodeGen and is committed so CI and ordinary builds do not need XcodeGen.
- Do not hand-edit `HOMEos.xcodeproj`. After changing `project.yml`, install the pinned generator with `XCODEGEN_BIN="$(scripts/install-xcodegen.sh)"`, run `"$XCODEGEN_BIN" generate --spec project.yml --project .`, and commit both the spec and regenerated project. Its post-generation hook only patches XcodeGen's known omitted local-package backlink and stabilises the local package's display name/UUID across checkout directory names.
- The app and test source roots use Xcode 16 synchronized folders (`defaultSourceDirectoryType: syncedFolder`). Adding or removing ordinary source files under `App/`, `HOMEosTests/` or `HOMEosUITests/` should not change `HOMEos.xcodeproj`; regenerate only when target structure, build settings, source-root configuration or `project.yml` itself changes.
- Build the app incrementally, for example:
  `xcodebuild build -project HOMEos.xcodeproj -scheme HOMEos -destination 'generic/platform=iOS Simulator' -derivedDataPath build/xcode-simulator/DerivedData CODE_SIGNING_ALLOWED=NO`
- Run the app UI tests on a dynamically selected iPad simulator:
  `xcodebuild test -project HOMEos.xcodeproj -scheme HOMEos -destination "platform=iOS Simulator,id=$(python3 scripts/select-ipad-simulator.py)" -derivedDataPath build/xcode-ui-test/DerivedData`
- Capture opt-in visual-review screenshots with `./scripts/capture-visual-screenshots.sh` (or pass individual capture names). Artifacts stay under ignored `build/visual-screenshots/`; the ordinary `HOMEos` scheme skips these capture tests and the dedicated `HOMEosVisualScreenshots` scheme selects them.
- Run the simulator smoke test with `./scripts/test-ios-simulator.sh`; it must print the exact `HOMEOS_SIMULATOR_TEST: PASS` result.
- Build the TrollStore package with `./scripts/build-unsigned-ipa.sh`; output belongs at `build/unsigned-ipa/HOMEos-unsigned.ipa`.
- Regenerate the original app icon with `swift scripts/render-app-icon.swift` when its drawing intentionally changes.

## Dependency constraints

- iOS/iPadOS deployment target remains 15.0.
- GRDB and BigInt are pinned exactly in `Package.swift`; do not use floating versions.
- Do not introduce dependencies that require iOS 16+.
- Do not use iOS 16+ API unless it is guarded and has a real iOS 15 fallback.

## Security and data rules

- Never commit `.env` or real credentials.
- SQLite is not a secret store; credentials belong behind `CredentialStore` / Keychain.
- Fixture data must remain clearly labelled and licensed/attributed correctly.
