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
