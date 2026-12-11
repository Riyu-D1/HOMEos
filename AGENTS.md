# HOMEos agent notes

## Build and test

- Normal build: `swift build`
- Local test on this machine: `./scripts/test-local.sh`
  - This uses the installed Xcode toolchain directly because `xcode-select` points to Command Line Tools and the Xcode licence has not been accepted.
  - Once the user accepts the Xcode licence and selects Xcode, plain `swift test` should work in a normal setup.
- Tests use Swift Testing (`import Testing`), not XCTest, so they can run locally without invoking Xcode's licence-gated XCTest platform lookup. Swift Testing is test-only and does not affect the iOS 15 runtime target.
- Avoid unnecessary clean builds on the user's Intel Mac; incremental `swift build` / `./scripts/test-local.sh` is normally sufficient.
- Hive Cognito/SRP tests are slow in unoptimised debug builds because pure-Swift BigInt modular exponentiation is expensive. Several seconds per authentication-path test is expected, not a hang.

## Dependency constraints

- iOS/iPadOS deployment target remains 15.0.
- GRDB and BigInt are pinned exactly in `Package.swift`; do not use floating versions.
- Do not introduce dependencies that require iOS 16+.

## Security and data rules

- Never commit `.env` or real credentials.
- SQLite is not a secret store; credentials belong behind `CredentialStore` / Keychain.
- Fixture data must remain clearly labelled and licensed/attributed correctly.
