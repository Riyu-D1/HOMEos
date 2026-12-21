# HOMEos licensing and fixture provenance

Last updated: 2026-12-20

This file records the licenses of runtime dependencies, behavioural references and copied/adapted fixture material. It is a compliance and provenance note, not legal advice.

HOMEos itself does not currently declare a project license in the repository root. That is a project-owner decision still to be made.

---

## 1. Direct Swift runtime dependencies

These packages are linked into HOMEos through Swift Package Manager. Exact versions are pinned in `Package.swift`.

| Package | Exact pin | License | Use in HOMEos |
|---|---:|---|---|
| [GRDB.swift](https://github.com/groue/GRDB.swift) | `7.12.1` | MIT | SQLite persistence for homes, rooms, integrations, devices, events, commands and settings. |
| [BigInt](https://github.com/attaswift/BigInt) | `6.0.1` | MIT | Arbitrary-precision arithmetic required for Hive Cognito SRP and Tapo TPAP P-256 point arithmetic. |
| [stasel/WebRTC](https://github.com/stasel/WebRTC) (app target only, pinned in `project.yml`) | `159.0.0` | WebRTC BSD-style + patent grant; packaging scripts BSD-3-Clause (see §2 evidence) | Ring live view and push-to-talk: one foreground peer connection, H.264 receive via VideoToolbox, microphone send. Binary is thin arm64, minos 12.0, embedded and ad-hoc signed under `HOMEos.app/Frameworks`. The core `HomeCore` package does not link it. |

Apple system frameworks/libraries used by the package include Foundation, CryptoKit, CommonCrypto, Security/Keychain, Network/BSD sockets and URLSession. They are platform dependencies, not copied third-party source.

No dependency may be floated to an uncontrolled version. Any new dependency must support iOS 15.0 and be added to this file before merge.

---

## 2. Binary dependency evidence (originally spike-only)

stasel/WebRTC was first used only in the isolated `Spikes/RingWebRTC` package. It is now also linked into the app target (see §1); the evidence below still applies.

| Package | Exact pin | License evidence | Use in this repository |
|---|---:|---|---|
| [stasel/WebRTC](https://github.com/stasel/WebRTC) | `159.0.0`, packaging revision `bd2581ba9b7303ce058fc29bf8b387736991a930` | The xcframework contains the WebRTC BSD-style license at `WebRTC.xcframework/LICENSE`. The exact upstream text for the M159 build is at `https://webrtc.googlesource.com/src/+/e4a7ca72d35873b589b3b5cb85bb016c60b2534d/LICENSE`; the additional patent grant is at `https://webrtc.googlesource.com/src/+/e4a7ca72d35873b589b3b5cb85bb016c60b2534d/PATENTS`. The stasel packaging scripts themselves are BSD-3-Clause in `stasel/WebRTC/LICENSE.md`. | Compile/link-only proof in `Spikes/RingWebRTC`; no Ring network traffic and no HOMEos app integration. |

Important compliance caveat: the stasel xcframework ships only the root WebRTC `LICENSE` file, while the binary contains statically linked third-party components such as BoringSSL, libsrtp, libvpx, Opus, Abseil and AV1 libraries. Those components are generally permissively licensed, but this spike did **not** perform a complete third-party attribution audit. The current IPA is a personal TrollStore development build, not a distribution. Before any wider distribution, collect the exact notices from the corresponding upstream `third_party` directories at commit `e4a7ca72d35873b589b3b5cb85bb016c60b2534d` and include them in the IPA/documentation. Codec patent exposure (especially H.264) is not resolved by the BSD license alone and remains a legal/distribution review item.

---

## 3. Behavioural references that are not linked or embedded

HOMEos ports protocol behaviour into native Swift. These references inform behaviour but are not runtime dependencies of HOMEos and Home Assistant itself is never run or embedded.

| Reference | License | How HOMEos uses it |
|---|---|---|
| [Home Assistant core](https://github.com/home-assistant/core) | Apache-2.0 | Behavioural source of truth for integration semantics, entity/capability mapping, polling/write confirmation and configuration flow. No Home Assistant runtime or server is embedded. |
| [python-kasa](https://github.com/python-kasa/python-kasa), pinned behaviour `0.13.0` | GPL-3.0-or-later | Behavioural reference for Tapo discovery, KLAP/AES/SMART protocol semantics and component mapping. HOMEos does not copy its implementation or fixture files. |
| [plugp100](https://github.com/petretiandrea/plugp100) | GPL-3.0-only | Secondary behavioural reference for Tapo protocol details. Not copied or linked. |
| `tapo-rs` | MIT (as recorded in `docs/research.md`) | Cleaner secondary implementation reference where Tapo behaviour is ambiguous. No wholesale copying. |
| [mihai-dinculescu/tapo](https://github.com/mihai-dinculescu/tapo) commit `d97dc99` (`tpap_protocol.rs`, `tpap_spake2p.rs`, `tpap_cipher.rs`) | MIT, Copyright (c) Mihai Dinculescu | TPAP login (SPAKE2+ `pake_register`/`pake_share`, password transforms, AES-128-CCM session) is ported to Swift in `Sources/HomeCore/Tapo/TpapSpake2p.swift`/`TpapTransport.swift`. Known-answer test vectors (RFC 9383 SPAKE2+, PBKDF2 halves, CCM session cipher, password transforms) are reused in `Tests/HomeCoreTests/TpapTests.swift`. No Rust code is linked or embedded. |
| [pyhive-integration / Pyhiveapi](https://github.com/Pyhass/Pyhiveapi), pinned behaviour `1.0.10` | MIT | Behavioural reference for Hive Beekeeper endpoints, Cognito SRP/device auth, token refresh, polling/cache behaviour, product shapes and commands. |
| [pyhive-integration 2.0.0b5](https://pypi.org/project/pyhive-integration/2.0b5/) | MIT metadata | Supplemental behavioural reference for weekly schedule validation, nested whole-week writes and post-write verification. No source file is copied. |
| Pyhass/Pyhive PRs [#149](https://github.com/Pyhass/Pyhive/pull/149) and [#194](https://github.com/Pyhass/Pyhive/pull/194) | MIT project | Supplemental behavioural evidence for Hive's account-level `/holiday-mode` endpoint, request/response fields, empty-json-object DELETE body and near-empty write responses. HOMEos implements the behaviour clean-room and copies no source or fixture file. |
| Pyhass/Hive-Custom-Component [PR #222](https://github.com/Pyhass/Hive-Custom-Component/pull/222) | MIT project | Supplemental behavioural evidence for active/scheduled/off presentation, intermittently omitted optional holiday fields and Hive's delayed active/off transitions. No source or fixture file is copied. |
| [ring-doorbell](https://github.com/python-ring-doorbell/python-ring-doorbell), pinned behaviour `0.11.0` | LGPL-3.0-or-later | Behavioural reference for Ring OAuth/session/device/history/media semantics. Not copied or linked. |
| [ring-client-api](https://github.com/dgreif/ring) | MIT | Implementation-oriented reference for Ring REST/auth/device/media/push-registration details. Synthetic fixture shapes may be informed by public type definitions. |
| [@eneris/push-receiver](https://www.npmjs.com/package/@eneris/push-receiver) `4.4.0` | MIT | Behavioural reference for Ring's FCM credential registration, MCS persistent-socket lifecycle, heartbeat/reconnect shape and Web Push payload decryption. Not copied, linked or embedded. |
| [firebase-messaging](https://pypi.org/project/firebase-messaging/) `0.4.0` | MIT | Independent behavioural reference for Android checkin/FCM registration, `mtalk.google.com:5228` MCS framing, login/heartbeat/data-message handling and payload decryption. Not copied, linked or embedded. |
| [http_ece](https://pypi.org/project/http-ece/) `1.2.2` | MIT | Reference and independent decryption validator for the legacy Web Push `aesgcm` scheme used by Ring FCM payloads. The spike implements the derivation with CryptoKit and embeds only synthetic test keys/ciphertext. |
| Chromium `checkin.proto`/`mcs.proto` schemas as vendored by `firebase-messaging` | BSD-style | Message/field-shape reference for the handwritten protobuf-wire subset in the spike. No `.proto` file, generated code or nontrivial source is copied into HOMEos. |

GPL/LGPL projects are treated as behavioural references only. Do not copy nontrivial code, comments, fixtures or file structure from them into HOMEos. If a future change requires copying any permissively licensed material, preserve copyright/license attribution and record it here.

---

## 4. Fixture provenance

### Tapo fixtures

Most Tapo fixtures are synthetic payload/protocol fixtures shaped from documented or independently observed behaviour and exact independently computed cryptographic vectors. They are not copied `python-kasa` or `plugp100` fixture files and contain no real credentials, device identifiers or network secrets.

`Tests/HomeCoreTests/Fixtures/tapo/tapo-positive-klap-v2-transcript-sanitized.json` is owner-supplied real-device evidence reduced to transport metadata only. It retains KLAP v2 paths, HTTP statuses, query-key names, encrypted byte counts and redacted-cookie presence from successful L900-5/P100 LAN sessions. The original capture is not committed; ciphertext, plaintext, credentials, tokens, email addresses, MAC/IP addresses, device IDs and decrypted payload fields are absent. Provenance and limitations are in `Tests/HomeCoreTests/Fixtures/tapo/README.md`.

### Hive fixtures

`Tests/HomeCoreTests/Fixtures/hive/nodes-all-pyhive-1-0-10-anonymized.json` is the already-anonymised parsed `/nodes/all` sample extracted from MIT-licensed `pyhive-integration==1.0.10` (`src/data/data.json`, copyright 2020 Pyhive).

Attribution and the upstream MIT license text are in:

- `Tests/HomeCoreTests/Fixtures/hive/README.md`
- `Tests/HomeCoreTests/Fixtures/hive/LICENSE.pyhive`

The fixture is not live account data and contains no real Hive credentials or identifiers.

### Ring fixtures

`Tests/HomeCoreTests/Fixtures/ring/ring-devices-synthetic.json` is synthetic fixture data shaped from public `ring-client-api` type definitions plus pinned `ring-doorbell`/Home Assistant Ring behaviour. It is not copied upstream fixture or account data and contains no real identifiers, tokens, locations or secrets.

Attribution notes are in `Tests/HomeCoreTests/Fixtures/ring/README.md`.

---

## 5. Security/privacy rule for fixtures and docs

Never commit real account credentials, refresh/access tokens, session cookies, hardware IDs tied to real accounts, exact home addresses, device serials, recording URLs, snapshots or video/audio derived from a real user's devices. If live validation evidence is needed later, redact and minimise it before committing, and prefer synthetic fixtures.

---

## 6. Design guidance reviewed for the ship polish

The 2026-12-20 wall panel pass revisited Hallmark, unslop, AI Design Skills and HomeViewPad for layout, spacing and screenshot review. No source, assets, themes or generated HTML from them is copied into HOMEos. The interface remains the native iPadOS 15 system described in `docs/design/design-system.md`.

| Reference | Licence | What was used |
|---|---|---|
| [Nutlope/hallmark](https://github.com/Nutlope/hallmark) | MIT | Prioritise everyday controls, reduce repeated headings and check contrast. Web themes and HTML were not used. |
| [heydamir/unslop](https://github.com/heydamir/unslop) | CC BY 4.0 | Damir Sokolovsky (@heydamir). Reviewed spacing, icons and copy in successive screenshot passes. No CSS or generated imagery is included. |
| [elayadesign/ai-design-skills](https://github.com/elayadesign/ai-design-skills) | MIT | Component-state discipline (every control has a visible idle, busy and failure state). Landing-page and Figma instructions were not used. |

Native Home-style SwiftUI projects that were inspected and not linked, because they require iPadOS 17 or later or are not SwiftUI:

| Reference | Licence | Why it was not reused |
|---|---|---|
| [kuscholar/HomeViewPad](https://github.com/kuscholar/HomeViewPad) | MIT | iPadOS 17+ glass widgets. Layout idea only: quiet tiles, large camera/climate moments, chrome that stays out of the way. |
| [kochj23/HomekitControl](https://github.com/kochj23/HomekitControl) | MIT | iOS 17+. Not copied. |
| [nitaybz/apple-home-dashboard](https://github.com/nitaybz/apple-home-dashboard) | MIT | Home Assistant Lovelace strategy, not native Swift. Not copied. |

## 7. Distribution note

The current install target is an unsigned development `.ipa` for TrollStore validation. Adding third-party bundled resources, copied fonts/media, dynamic libraries or additional package dependencies may change distribution obligations. Update this file and the IPA packaging documentation before adding them.
