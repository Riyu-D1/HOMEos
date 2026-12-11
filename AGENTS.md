# HOMEos agent notes

## Build and test

- Normal build: `swift build`
- Normal test: `swift test`
- `./scripts/test-local.sh` is the compatibility fallback for machines where `xcode-select`/licence state breaks plain SwiftPM testing.
- Tests use Swift Testing (`import Testing`), not XCTest. Swift Testing is test-only and does not affect the iOS 15 runtime target.
- Use incremental builds; clean builds are rarely needed.
- Hive Cognito/SRP tests are slow in unoptimised debug builds because pure-Swift BigInt modular exponentiation is expensive. Several seconds per authentication-path test is expected, not a hang.

## Dependency constraints

- iOS/iPadOS deployment target remains 15.0.
- GRDB and BigInt are pinned exactly in `Package.swift`; do not use floating versions.
- Do not introduce dependencies that require iOS 16+.

## Security and data rules

- Never commit `.env` or real credentials.
- SQLite is not a secret store; credentials belong behind `CredentialStore` / Keychain.
- Fixture data must remain clearly labelled and licensed/attributed correctly.
