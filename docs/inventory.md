# Live device inventory

This inventory was built from the owner's real Hive, Ring and Tapo accounts using `homecore-cli` in read-only mode. It intentionally contains no serial numbers, device IDs, MAC addresses, IP addresses, account identifiers, addresses or credentials.

## Verification record

| Vendor | Sign-in | Inventory method | Verified at | Notes |
| --- | --- | --- | --- | --- |
| Hive | verified live | Beekeeper `nodes/all` through `homecore-cli list hive --json` | 2026-12-14 | Email/password plus owner-entered SMS 2FA. |
| Ring | verified live | Ring `ring_devices` through `homecore-cli list ring --json` | 2026-12-14 | Email/password plus owner-entered SMS 2FA. |
| Tapo | verified live | Tapo LAN discovery through `homecore-cli list tapo --json` | 2026-12-13 | Devices were controllable then under the owner's previous supervised test; current work is read-only. A rediscovery attempt on 2026-12-14 did not receive discovery responses, so the detailed Tapo rows below come from the 2026-12-13 verified inventory. |

No write/control command was run while compiling this inventory.

## Observed account summary

- **Hive:** one heating zone. There is **no hot-water product** on the account.
- **Ring:** three video devices: one battery doorbell and two battery cameras, plus one Chime Pro. There is **no Ring Alarm base station**, so arm/disarm modes are not currently present, and none of the video devices expose floodlight controls.
- **Tapo:** one colour bulb, one colour light strip and one mini smart plug. The expected L900 strip and P100 plug are present; an additional L530 bulb is also present.

## Logical devices exposed by HOMEos

| Vendor | Name | Model / type | Live connectivity | Capabilities detected | Current live state evidence | HOMEos room |
| --- | --- | --- | --- | --- | --- | --- |
| Hive | Zone 1 | `SLR1` heating zone product | online | thermostat 5–32 °C; modes schedule/manual/off; heating boost 5–32 °C; Heat on Demand support; battery; connectivity | 20.8 °C current, 7.0 °C target, schedule mode, idle heating action, 60% battery, signal 100 | unassigned |
| Ring | Front Door | `cocoa_doorbell` battery video doorbell | online | camera snapshots and recording history; motion events; ding events; battery; connectivity | 73% battery, Wi‑Fi RSSI −44 dBm | unassigned |
| Ring | Front | `cocoa_camera_v2` battery camera | online | camera snapshots and recording history; motion events; siren; battery; connectivity | battery reported 0/lowest, Wi‑Fi RSSI −42 dBm, siren inactive | unassigned |
| Ring | Conservatory | `cocoa_camera_v2` battery camera | online | camera snapshots and recording history; motion events; siren; battery; connectivity | 100% battery, Wi‑Fi RSSI −59 dBm, siren inactive | unassigned |
| Tapo | living room light | `L530` colour bulb, hardware 3.0, firmware 1.4.4 | online when inventoried | power; brightness; HSV colour; colour temperature 2500–6500 K; light effects; connectivity | reachable and state-read during the 2026-12-13 live verification | unassigned |
| Tapo | printer lights | `L900` colour light strip, hardware 1.0, firmware 1.4.3 | online when inventoried | power; brightness; HSV colour; colour temperature 2500–6500 K; connectivity | online during the 2026-12-13 live verification; brightness state was read live | unassigned |
| Tapo | lights | `P100` mini smart plug, hardware 2.0, firmware 1.4.6 | online when inventoried | power; connectivity | online during the 2026-12-13 live verification; power state was read live | unassigned |

### Important capability details

- **Hive hot water:** absent. Hot-water UI should remain capability-generated and appear only if a future Hive hot-water product is added.
- **Hive holiday mode:** the account-level holiday-mode object exists and is currently inactive/disabled with a 7 °C setting. This is backend evidence only; it was not changed.
- **Hive schedule:** the live heating zone reports a full seven-day schedule with six slots per day in the Europe/London timezone.
- **Ring recordings:** all three video devices report recording/VOD enabled in the device payload. The raw subscription flags are not uniform: the doorbell reports subscribed while the two cameras report unsubscribed even though recording flags are enabled. Treat playback support as unproven until a read-only recording fetch is verified.
- **Ring lights/floodlights:** none of the three video devices exposes light or floodlight settings. The two stick-up cameras expose sirens; the doorbell does not.
- **Ring modes/arming:** no Ring Alarm base station or modes-capable device was returned, so arm/disarm is unavailable on the current account.
- **Tapo energy metering:** the owned P100 does not expose energy metering. Energy UI must be capability-generated for future models such as P110/P115 rather than shown for this plug.
- **Tapo schedules/timers/away mode:** not yet exposed through HOMEos's adapter even though the SMART protocol support is expected on these device families. This is a parity gap, not evidence that the hardware lacks the feature.

## Raw account hardware not yet represented as separate HOMEos devices

These devices are part of the live accounts and are recorded so onboarding does not mistake them for unsupported or duplicate devices.

| Vendor | Name | Model / type | Role | Current treatment |
| --- | --- | --- | --- | --- |
| Hive | Hub | `NANO2` hub | Hive hub/bridge infrastructure | not a user-control tile |
| Hive | Thermostat 2 | `SLT3` thermostat UI device | thermostat hardware associated with Zone 1 | represented through the Zone 1 heating product |
| Hive | Zone 1 | `SLR1` boiler module | receiver/boiler module associated with Zone 1 | represented through the Zone 1 heating product |
| Ring | Downstairs Chime | `chime_pro_v2` Chime Pro | doorbell chime/network accessory | not yet represented; no control contract currently exposed |

## Inventory confidence

- Hive rows are high confidence and current as of 2026-12-14.
- Ring rows are high confidence and current as of 2026-12-14.
- Tapo rows are high confidence for model/capability identity from 2026-12-13, but current 2026-12-14 LAN reachability still needs a successful read-only rediscovery or targeted reconnect check.
