# HOMEos

Native smart-home controller core for an iPad mini 4 running iPadOS 15.

This repository contains the backend/core Swift package, integration research, architecture documentation, the `homecore-cli` validation harness, an unsigned TrollStore diagnostics shell, fixtures, scripts, and progress logs. The SwiftUI product frontend is intentionally out of scope for this phase; `AppShell/` is only a minimal native diagnostics container used to exercise backend login, device control, events, packaging, startup, Keychain and Security.framework behaviour.

The original product brief is preserved in `docs/brief/`.

## Verification commands

```bash
swift build
swift test
./scripts/build-unsigned-ipa.sh
./scripts/test-ios-simulator.sh
```

`build-unsigned-ipa.sh` writes `build/unsigned-ipa/HOMEos-unsigned.ipa`. “Unsigned” here means no Apple signing identity or provisioning profile; the app is ad-hoc/fake signed with the minimal TrollStore keychain and multicast entitlements required at runtime. Physical iPad/TrollStore installation is still unverified in this phase. Exact installation steps are in `docs/trollstore-debug-install.md`.

## Live-account capture harness

For real-account adapter validation, run `homecore-cli` with `HOMECORE_CAPTURE_DIR` pointing outside the repository, for example:

```bash
HOMECORE_CAPTURE_DIR="$HOME/homeos-captures/hive" swift run homecore-cli list hive --json
```

The CLI writes `http-capture.jsonl` through a sanitizing recorder that removes credentials, tokens, emails, stable identifiers, serials, locations and binary media before disk write and applies user-only macOS permissions. Captures are diagnostic evidence, not committed fixtures: review them manually before extracting smaller licensed/synthetic fixture cases, and never commit the capture directory. Capture writes fail closed: if evidence cannot be written, the CLI command fails rather than silently discarding it.
