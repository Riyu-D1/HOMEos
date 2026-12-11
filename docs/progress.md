# HOMEos implementation progress

Last updated: 2025-12-21

This file is the honest verification log. It distinguishes code that merely exists, behaviour verified against synthetic fixtures/reference vectors, and behaviour verified against real devices.

## Verified locally

| Area | Status | Evidence |
|---|---|---|
| HomeCore foundation | macOS `swift build` passes | domain model, adapter protocol, persistence, credential-store abstraction, event bus, `HomeController` facade |
| HomeCore tests | 31 tests in 9 suites pass on macOS | `scripts/test-local.sh` |
| Tapo KLAP v1/v2 crypto | fixture/reference-vector tested | exact upstream-derived vectors for auth hashes, handshake digests, AES-CBC payloads, sequence/signature validation |
| Tapo AES securePassthrough | scripted fixture tested | RSA-1024 SPKI handshake, fixed 314-byte handshake body/header, PKCS#1 decrypt, login, token URL, encrypted passthrough |
| Tapo UDP discovery framing | reference-vector tested | XOR algorithm, CRC32, modern discovery header/CRC framing, RSA OAEP-SHA1 round trip |
| Tapo SMART protocol | scripted fixture tested | single-request envelopes, 5-method batching with fallback to individual requests, terminal UUID/time fields, authentication/non-retryable error mapping |
| Tapo adapter | scripted end-to-end KLAP fixture tested | discovery-provider initialisation, component negotiation, bulb mapping, power/brightness/HSV/colour-temperature/effect writes plus verified refresh |
| Component/capability mapping | synthetic fixture tested | brightness, HSV, colour-temperature range/degenerate range, light effects, energy milliwatt→watt conversion, stable IDs |
| Foreground resume | unit tested | adapters are restarted before refresh after backgrounding |

## Implemented but not yet proven against real devices

- Tapo UDP broadcast/unicast discovery on a real LAN. The implementation uses BSD UDP sockets for upstream-compatible unconnected datagram semantics; iOS local-network permission, router isolation and broadcast behaviour still need iPad validation.
- KLAP/AES interoperability with real firmware. The implementation follows pinned `python-kasa==0.13.0` behaviour and passes synthetic wire fixtures, but no physical Tapo device has been contacted yet.
- Manual-host probing when UDP discovery is blocked. It tries SMART KLAP v2/v1 and AES login v1/v2, but real firmware behaviour may differ.
- Tapo light-effect activation. Basic enable/disable by rule ID is implemented and fixture-tested; upstream brightness-editing behaviour for active effects is not fully ported yet.
- Tapo energy metering state. The milliwatt-to-watt conversion is fixture-tested, but no real P110/P115-class device has validated firmware-version-specific energy methods.
- Tapo device churn/IP changes. Stable-ID mismatch protection exists, but real DHCP rediscovery needs validation.

## Deliberately deferred or unsupported in the first Tapo milestone

- Legacy XOR device control transport. XOR discovery framing/encryption is implemented and tested, but legacy IoT JSON command transport is not yet part of the first SMART plug/bulb adapter milestone.
- SMART camera HTTPS/SSL AES transport.
- Tapo hub children/power-strip child control.
- Dynamic light-effect brightness editing through `edit_dynamic_light_effect_rule`.
- List pagination for rarely large SMART list responses.

## Environment blockers

- Local `xcodebuild`/iOS validation is blocked until the Xcode licence is accepted with administrator privileges (`sudo xcodebuild -license`). CI validation is still pending too.
- The Mac's system disk was nearly full during implementation. HOMEos build artifacts were cleaned once with `swift package clean`; no user data was removed. At the time of the last successful build there was enough space for tests, but the broader disk issue still needs attention.
- No real Tapo, Hive or Ring accounts/devices have been tested yet.
- `homecore-cli` is still a scaffold and cannot yet exercise the Tapo adapter.

## Licensing/fixture hygiene

- `python-kasa` and `plugp100` are GPL-licensed behavioural references only. HOMEos does not copy their implementation or fixture files.
- Tapo tests use synthetic fixture payloads shaped from documented/observed protocol behaviour and exact independently computed cryptographic vectors.
- `tapo-rs` remains the cleaner MIT-licensed secondary implementation reference where behaviour is ambiguous.
