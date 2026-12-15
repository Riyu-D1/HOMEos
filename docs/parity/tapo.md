# Tapo feature parity research

Research date: 2026-12-15. Author: mainline agent after the original parity subagent stalled. This is a research/planning document — it does not change any product code. Companion documents: `docs/parity/hive.md` (same structure), `docs/inventory.md` (owner's live inventory), `docs/architecture.md` (transport evidence), `docs/progress.md` (test evidence).

## 1. Scope, constraints and how to read this document

HOMEos is a native Swift/SwiftUI iPadOS 15 app targeting an iPad mini 4 (A8, 2 GB RAM, 1024×768). There is **no server or bridge of any kind**. For Tapo this is a natural fit: Tapo devices are controlled **entirely over the LAN** by the official app for everything in the owner's daily use — the vendor cloud is only needed for initial pairing, sharing, cloud-side scenes and firmware delivery, none of which are required for control. The iPad talks KLAP/AES over HTTP to each device directly, plus XOR-framed UDP broadcast for discovery.

The owner's live inventory (`docs/inventory.md`, verified 2026-12-13) is:

- **L530** colour bulb ("living room light"), hw 3.0 / fw 1.4.4 — power, brightness, HSV colour, colour temperature 2500–6500 K, light effects
- **L900** colour light strip ("printer lights"), hw 1.0 / fw 1.4.3 — same lighting surface as L530
- **P100** mini smart plug ("lights"), hw 2.0 / fw 1.4.6 — power only; **no energy metering**

The owner-required P0 for Tapo is "everything the Tapo app does for the L900 and P100: on/off, brightness, colour, effects/scenes, schedules/timers/away mode, energy usage where supported, plus hubs/children when added."

### Status labels

Each row ends with exactly one status describing the **current HOMEos implementation**:

| Label | Meaning |
|---|---|
| `drafted` | researched here; no implementation |
| `implemented` | code exists and passes fixture/unit tests, no live evidence yet |
| `verified live` | exercised successfully against the owner's real devices |
| `verified on iPad` | exercised on the physical iPad mini 4 |

Live-verification record to date (from `docs/progress.md` and `docs/inventory.md`): KLAP v2 login, LAN discovery, list/state decoding, P100 power off/on and L900 brightness 40→100 were verified live on 2026-12-13 **under the owner's previous supervised test window**. Since then the owner has forbidden live control writes; read-only rediscovery on 2026-12-14 late evening received no discovery responses (devices possibly unpowered overnight — unresolved, owner question pending). Nothing is `verified on iPad` yet.

### Sources used

Reverse-engineered open-source clients (primary wire-format evidence):

- **python-kasa** (`python-kasa[speedups]==0.13.0` pinned as HOMEos's behavioural reference, `docs/architecture.md` line 21) — <https://github.com/python-kasa/python-kasa>; inspected at current master for this document. SMART modules under `kasa/smart/modules/`, legacy IoT protocol under `kasa/iot/`.
- **mihai-dinculescu/tapo** (Rust client, the other mature SMART implementation) — <https://github.com/mihai-dinculescu/tapo>; source of the `get_schedule_rules`/`get_countdown_rules`/`get_antitheft_rules` wire shapes HOMEos's automation mapper mirrors.
- **Home Assistant core `tplink` integration** — <https://github.com/home-assistant/core/tree/dev/homeassistant/components/tplink>; UX evidence for how device-local features surface.
- **plugp100** (Python KLAP/P100 client) — <https://github.com/petretiandrea/plugp100>; independent handshake evidence.
- HOMEos's own fixtures: `Tests/HomeCoreTests/Fixtures/tapo/` (synthetic SMART payloads; an owner-provided sanitised live LAN capture contributes transport sizes only).

Official TP-Link documentation (feature/UX evidence): Tapo app user guides and per-model FAQ pages on tp-link.com support. Where a feature's wire path is uncertain or inferred, the row says so **in bold**.

---

## 2. Transport and protocol reference (wire evidence)

### 2.1 Discovery — implemented, partially verified live

UDP broadcast to `255.255.255.255:20002` with XOR-obfuscated payload (`0xFF` key schedule), 16-byte modern discovery header carrying a CRC32 of the body. Devices reply with encrypted-ish identity blobs (RSA OAEP-SHA1 for modern devices). Evidence: python-kasa `kasa/discover.py`, HOMEos `TapoDiscoveryPrimitives.swift` reference-vector tests (XOR algorithm, CRC32, header framing, RSA round trip). HOMEos additionally supports targeted unicast rediscovery to `manualHosts` entries when broadcast yields nothing — **the manualHosts path is implemented but has no CLI injection surface yet and no live evidence either way** (see `docs/progress.md` rediscovery note).

Cost on A8: negligible; one broadcast per refresh cycle plus per-device HTTP handshakes.

### 2.2 Session transports — implemented, KLAP verified live

- **KLAP v2/v1** (modern firmware, all three owned devices): two-step handshake (seed exchange with SHA-256/SHA-1 credential hashes), then AES-CBC encrypted request/response with per-message sequence/signature. Evidence: python-kasa `kasa/transports/klaptransport.py`, plugp100, HOMEos `KlapTransport.swift`/`KlapEncryptionSession.swift` vector tests; live-verified against L530/L900/P100 on 2026-12-13.
- **AES securePassthrough** (legacy firmware fallback): RSA-1024 SPKI handshake with fixed 314-byte body, PKCS#1 decrypt, symmetric key seed, encrypted passthrough envelope. Fixture-tested only; none of the owner's devices need it, kept for future older hardware.

### 2.3 SMART request protocol — implemented

JSON-RPC-ish envelopes over the session transport: single-request `{"method": ..., "params": ...}` or `multipleRequest` batching up to 5 methods with automatic fallback to individual requests; `start_index`/`sum` pagination for rule lists with empty-page protection. Evidence: `TapoSmartProtocol.swift`, batching/pagination tests.

A8 cost: trivial JSON; the dominant cost is the per-device HTTP round trips, bounded by the 5-method batch. Polling cadence must respect the power/energy budgets in `docs/architecture.md`.

---

## 3. Feature parity matrix

### 3.1 Core control — all three devices

| Function | Wire path | No-server feasible | A8 cost | Priority | Status |
|---|---|---|---|---|---|
| Power on/off | `set_device_info` `device_on` (bool) over KLAP | yes | trivial | **P0** | `verified live` (P100, 2026-12-13 supervised window; L530/L900 power writes fixture-only) |
| State read (on/off, RSSI, firmware, model) | `get_device_info` | yes | trivial | **P0** | `verified live` |
| Reachability/offline handling | transport failure classification + broadcast rediscovery + `manualHosts` fallback | yes | trivial | **P0** | `implemented`; rediscovery-under-midnight-conditions unresolved, owner question pending |
| Device rename on device | `set_device_info` `nickname` (base64-ish encoding per python-kasa) | yes | trivial | P1 | `drafted` — HOMEos currently names devices locally only; the official app writes the device-side nickname |
| Location/timezone sync | `set_device_info`/time component writes the app performs silently | yes | trivial | P2 | `drafted` — devices keep their own clocks; drift affects schedule display honestly |

### 3.2 Lighting — L530 bulb, L900 strip

| Function | Wire path | No-server feasible | A8 cost | Priority | Status |
|---|---|---|---|---|---|
| Brightness 1–100 | `set_device_info` `brightness` | yes | trivial | **P0** | `verified live` on L900 (40→100 supervised window); L530 fixture-only for writes |
| Colour (hue/saturation) | `set_device_info` `hue`/`saturation` (with `color_temp=0` transition semantics) | yes | trivial | **P0** | `implemented` (fixture-tested write encoding incl. HSV range validation) |
| Colour temperature 2500–6500 K | `set_device_info` `color_temp` | yes | trivial | **P0** | `implemented` |
| Lighting effects — built-in presets (Aurora, Party, Ocean, …) | `set_lighting_effect` with static/dynamic effect object; presets enumerated by `get_lighting_effect` capability negotiation | yes | trivial | **P0** (owner: "effects/scenes") | `implemented` — `.setLightEffect` write path fixture-tested; **preset catalogue completeness is inferred from python-kasa `lighteffect.py` and not yet compared against the real Tapo app list for L530/L900** |
| Lighting effects — custom user-created effects | same wire object, user-defined sequences | yes | trivial wire, moderate UI cost | P1 | `drafted` — display/selection of existing effects first; editor UI not designed |
| Light strip addressable segments (L920/L930 class) | `lightstripsegment` module in python-kasa; per-segment colour arrays | yes | trivial | n/a today — **owner's L900 is single-zone**; light up automatically if a segmented strip is added | `drafted` |
| Music sync / rhythm mode | **No device wire API**: the Tapo app uses the phone/tablet microphone and pushes rapid colour writes. Reproducible in HOMEos as an app-side feature using the iPad mic + effect writes, but real-time colour churn over KLAP on A8 is unmeasured | yes in principle | high CPU/thermal risk on A8 — needs measurement | P2 | `drafted` — honest note: latency and heat may make this poor on iPad mini 4 |
| Gentle on/off (transition fade) | brightness transition fields in effect/device writes; exact SMART field inference from python-kasa `lighttransition.py` | yes | trivial | P2 | `drafted` — **wire details uncertain for SMART bulbs** |
| Circadian / auto lighting | newer Tapo app versions expose circadian scheduling; **wire path unclear — likely implemented as app-managed schedule rules or a firmware feature on newer hardware** | uncertain | — | P2 | `drafted` — treat as unproven until seen in captures |

### 3.3 Device-local automation — schedules, timers, away mode

Wire evidence: mihai-dinculescu/tapo `get_schedule_rules`/`get_countdown_rules`/`get_antitheft_rules` and edit/add/remove variants, mirrored in `TapoAutomationMapper.swift`. Devices keep these rules **on-device** in wall-clock time; they fire without any network at all. This is the strongest argument for the no-server architecture: HOMEos is an editor, the devices are the runtime.

| Function | Wire path | No-server feasible | A8 cost | Priority | Status |
|---|---|---|---|---|---|
| View schedule rules | `get_schedule_rules` (paginated) | yes | trivial | **P0** | `implemented` — merged in PR #72; detail UI in PR #74 (in review); **live read against real devices still pending** |
| Add/edit/enable/disable/delete schedule rules | `add_schedule_rule`/`edit_schedule_rule`/`remove_schedule_rule` wire payloads | yes | trivial | **P0** | `implemented` — same status; write payloads fixture-tested incl. unknown-field preservation |
| Clock-time and solar (sunrise/sunset ± offset) rules | `time_type` clock vs solar with minute offsets | yes | trivial | **P0** | `implemented` — solar editing supported in PR #74 UI |
| Countdown timer arm/cancel | `get_countdown_rules`/`edit_countdown_rule` | yes | trivial | **P0** | `implemented` — one armed timer per device, enforced honestly in UI copy |
| Away mode (anti-theft random on/off windows) | `get_antitheft_rules`/`edit_antitheft_rule` family | yes | trivial | **P0** | `implemented` — **away-mode write payloads remain inferred/fixture-only and are explicitly labelled not-live-verified in `docs/frontend-contract.md`** |
| Device-local wall-clock semantics | rules store local times; no timezone conversion in HOMEos | yes | — | **P0** correctness note | `implemented` — documented in frontend contract |

### 3.4 Energy monitoring

| Function | Wire path | No-server feasible | A8 cost | Priority | Status |
|---|---|---|---|---|---|
| Current power / energy stats | `get_energy_usage` where `energy_monitoring` component present (P110/P115 plugs; **not owner's P100**) | yes | trivial | P1 (owner: "energy usage where supported" — and it is not supported on his plug) | `implemented` — capability-generated: adapter reads it when the component exists (fixture-tested milliwatt→watt conversion); UI must appear automatically for future metering models and stay absent for P100 |

### 3.5 Plugs and device settings

| Function | Wire path | No-server feasible | A8 cost | Priority | Status |
|---|---|---|---|---|---|
| Status LED on/off (plug indicator) | `led` module per python-kasa SMART modules | yes | trivial | P2 | `drafted` |
| Power-on behaviour / default state | `default_states` object in device info write | yes | trivial | P1 | `drafted` — useful after power cuts; official app exposes per-model |
| Overheat protection status | `overheatprotection` module (read-only signal) | yes | trivial | P2 | `drafted` |
| Power protection threshold (newer plugs) | `powerprotection` module | yes | trivial | P2 — not on P100 | `drafted` |
| Firmware update check/trigger | `firmware` module: `get_fw_download_state`, update trigger | yes wire-wise, but **firmware delivery may require vendor-cloud fetch; treat trigger as risky and read-only until researched** | — | P2 | `drafted` — HOMEos will report versions, not initiate updates, for the foreseeable future |

### 3.6 Tapo app cloud-side features — honest exclusions

These are part of the official app surface but live in TP-Link's cloud rather than the device LAN. They cannot be reproduced without either reverse-engineering the vendor cloud (possible but out of scope today) or running our own server (forbidden). The rows exist so the matrix is complete and honest rather than silently missing them.

| Function | Why | Priority | Status |
|---|---|---|---|
| Scenes / Smart Actions (cross-device automations, "if motion then light") | cloud/hub-side automation CRUD; no documented LAN wire API for hubless devices | P1 long-term | `drafted` — blocked on vendor-cloud research; HOMEos's own automation layer could eventually cover cross-device logic honestly as an app-side runtime |
| Device sharing between TP-Link accounts | account-cloud feature | n/a | excluded — single-owner household kiosk |
| Remote control away from home | the vendor cloud relay; HOMEos is a wall/desk panel on the home LAN | n/a | excluded by design |
| Home/Away geofencing | phone-location cloud feature; the iPad is stationary | n/a | excluded by design |

### 3.7 Hubs and child devices — future purchases

The adapter already implements the upstream-compatible `control_child` envelope with fixture coverage for: power-strip child sockets, hub-connected plugs/switches, TRV setpoint/frost protection, and contact/motion/temperature sensor state. New child hardware the owner buys (KE100 TRV kit, T100/T110/T310 sensors, P300 strip) should appear through capability-generated presentation **without new UI code** — this is a core design requirement (step 4 of the brief) and is partially implemented today: mapping is fixture-tested, but the automatic "New device" onboarding card flow is **not yet implemented** (tracked in `docs/progress.md`).

| Function | Wire path | Status |
|---|---|---|
| Hub discovery + child enumeration | hub component negotiation, `get_child_device_list` family | `implemented` fixture-only (no hub in owner inventory) |
| TRV control | `control_child` temperature writes | `implemented` fixture-only |
| Sensor state display | child component state reads | `implemented` fixture-only |

---

## 4. Parity gaps and priority order

What the owner uses daily in the Tapo app, in the order HOMEos should finish it:

1. **P0 control surface** — power/brightness/colour/colour-temp/effects: implemented and partially live-verified; **remaining gap is live verification of reads plus the L530 write paths, blocked on the devices being reachable again** (owner question: are they powered off overnight?).
2. **P0 device-local automation** — schedules/timers/away: implemented end-to-end (backend merged, UI PR #74 in review); live verification pending same reachability question.
3. **P1 new-device onboarding** — automatic "New device" card flow: not yet implemented; the single biggest ease-of-use gap.
4. **P1 default states / device-side rename** — small adapter write paths, no design blockers.
5. **P1 custom lighting-effect editor** — UI-heavy, wire-simple.
6. **P2** — LED control, overheat/power protection display, transition fades, music sync, firmware reporting.

## 5. Open questions requiring live evidence (read-only unless noted)

1. Do the owned L530/L900/P100 expose `get_schedule_rules` with any pre-existing rules configured in the Tapo app? (informs whether rule-ID formats in fixtures match reality — **read-only**)
2. Does the L900's effect catalogue over `get_lighting_effect` match the python-kasa preset list? (**read-only**)
3. Away-mode write payload correctness — first live write requires owner approval.
4. Do the devices answer XOR discovery when powered but idle overnight, or is broadcast loss the rediscovery failure mode? Targeted unicast probe against last-known IPs would settle it (**read-only**).
