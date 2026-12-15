# Ring feature parity research

Research date: 2026-12-15. Author: mainline agent after the original parity subagent stalled. This is a research/planning document — it does not change any product code. Companion documents: `docs/parity/hive.md`, `docs/parity/tapo.md`, `docs/research-notes/ring-webrtc.md` (the dedicated WebRTC protocol evidence), `docs/inventory.md`, `docs/progress.md`.

## 1. Scope, constraints and how to read this document

HOMEos is a native Swift/SwiftUI iPadOS 15 app on an iPad mini 4 (A8, 2 GB RAM). There is **no server or bridge of any kind** — critical for Ring because everything Ring involves the vendor cloud: cameras do not expose a usable LAN control API. The owner constraint is still satisfied because the iPad talks **directly to Ring's own cloud endpoints** (HTTPS REST + WebSocket signalling), exactly as the official Ring app and the reverse-engineered clients do. No HOMEos-operated infrastructure exists or is needed — see `docs/research-notes/ring-webrtc.md` for the full protocol evidence.

The owner's live inventory (`docs/inventory.md`, verified 2026-12-14):

- **Front Door** — `cocoa_doorbell` battery video doorbell: snapshots, recording history, motion+ding events, battery
- **Front** — `cocoa_camera_v2` battery camera: snapshots, recording history, motion events, **siren**, battery
- **Conservatory** — `cocoa_camera_v2` battery camera: same as Front
- **Downstairs Chime** — `chime_pro_v2` Chime Pro accessory
- **No Ring Alarm base station** → arm/disarm modes do not exist on this account
- **No floodlight devices** → light control rows are future-only

The owner-required P0 set: a grid of all 3 cameras with recent snapshots; tap to live view; two-way talk; motion/ding event history with recorded clip playback if the plan allows; floodlight/siren/lights where supported; arm/disarm if present.

### Status labels

| Label | Meaning |
|---|---|
| `drafted` | researched here; no implementation |
| `implemented` | code exists, fixture/unit tests pass, no live evidence |
| `verified live` | exercised against the real Ring cloud/devices |
| `verified on iPad` | exercised on the physical iPad mini 4 |

Live-verification record: OAuth email/password + owner-entered SMS 2FA verified live 2026-12-14; `ring_devices` inventory read verified live; no write or media path has been exercised live. Recording playback is **unproven** even though all three devices report recording/VOD enabled — the doorbell reports subscribed while the two cameras report unsubscribed in raw flags (typical Protect-plan-per-device ambiguity; needs a read-only playback attempt to settle).

### Sources used

- **dgreif/ring** (`ring-client-api` 15.x) — <https://github.com/dgreif/ring>; inspected at current master for this document. The primary wire evidence for session/device REST APIs, live-call signalling and push-receiver alerts.
- **python-ring-doorbell** — <https://github.com/python-ring-doorbell/python-ring-doorbell>; independent REST evidence.
- **Home Assistant core `ring` integration** — <https://github.com/home-assistant/core/tree/dev/homeassistant/components/ring>; UX/behaviour evidence incl. WebRTC live view in the browser frontend.
- **HOMEos's own WebRTC protocol evidence** — `docs/research-notes/ring-webrtc.md`: line-referenced analysis of both signalling paths, the media stack requirements, compile/link results and the foreground-push spike.
- Official Ring documentation: support.ring.com feature articles per device class.

---

## 2. Transport and API reference (wire evidence)

### 2.1 Authentication — implemented, verified live

OAuth2 password grant at `https://oauth.ring.com/oauth/token` with hardware ID + 2FA flow (`ring-client-api` `rest-client.ts` lines 391+): initial password auth returns `412` needing the SMS/app code; retry with the code in the `2fa-support`/`2fa-code` headers. Refresh tokens rotate — responses occasionally omit the refresh token, in which case the previous one is kept. HOMEos implements this in `RingAPIClient.swift` and verified it live on 2026-12-14.

A8 cost: trivial HTTPS+JSON. Token lifecycle is the only subtlety — rotation edge cases are fixture-tested.

### 2.2 REST surface — partially implemented

Base URLs (ring-client-api `rest-client.ts` lines 53-55):

- `https://api.ring.com/clients_api/` — legacy session + dings + device control
- `https://api.ring.com/devices/v1/` — modern device management
- `https://api.ring.com/commands/v1/` — command channel

Key endpoints used by the reference clients and their HOMEos state:

| Endpoint | Purpose | HOMEos state |
|---|---|---|
| `POST clients_api/session` | session creation | `implemented`, verified live |
| `GET clients_api/ring_devices` | inventory | `implemented`, verified live |
| `GET clients_api/dings/active` | active motion/ding poll | `implemented` fixture-tested |
| `GET clients_api/doorbots/history` | event history metadata | `implemented` fixture-tested |
| `PUT devices/v1/devices/{id}/settings` | device settings writes | `drafted` |
| `POST clients_api/doorbots/{id}/siren_on`/`siren_off` | siren control | `implemented` (post-write lag suppression fixture-tested) |
| `clients_api/doorbots/{id}/floodlight_light_on/off` | light control | `implemented` capability-generated; no owner device exposes it |
| `GET api.ring.com/recordings/public/footages/{id}?start_at_ms=…` | recording timeline metadata | `drafted` |
| `GET clients_api/doorbots/{id}/vod` (per-ding recording URL) | signed playback URL | `drafted` — the playback row below |
| `POST app-api clap/ticket/request/signalsocket` | websocket ticket for live-call signalling | `drafted` — protocol fully evidenced in ring-webrtc.md |
| snapshot image endpoints (`clients_api/snapshots/…` / `image-upload` timestamps) | still frames | `implemented` — see matrix |

### 2.3 Live view media path — protocol evidenced, implementation pending

Full evidence in `docs/research-notes/ring-webrtc.md`: Ring live view is client-side WebRTC — the camera and the client exchange SDP offer/answer and trickle ICE candidates through Ring-operated websocket/REST signalling, then media flows peer-to-peer (or TURN-relayed) as standard WebRTC RTP. **No HOMEos server is required; the hard problem is validating a native WebRTC stack on iPadOS 15/A8**, not the no-server constraint. Two-way talk is the send direction of the WebRTC audio track plus a speaker-activation signalling message. The spike has positive compile/link evidence for stasel WebRTC M159 and a Ring-shaped SDP; physical runtime validation is still missing.

---

## 3. Feature parity matrix

### 3.1 The owner's daily P0 surface

| Function | Wire path | No-server feasible | A8 cost | Priority | Status |
|---|---|---|---|---|---|
| Camera grid with recent snapshots | snapshot endpoints: Ring cameras upload periodic/event snapshots when the plan allows; clients poll `clients_api/doorbots` timestamp fields and fetch image bytes | yes | low — static JPEG decode, one tile refresh cadence | **P0** | `implemented` (snapshot capability + refresh pipeline fixture-tested); **live snapshot fetch not yet exercised** |
| Live view | WebRTC SDP/ICE over Ring signalling websocket (or REST SDP exchange); media direct | yes — protocol proven client-side; native framework compile/link evidence positive | **high** — H.264 hardware decode required, memory ceiling tight on 2 GB A8; one stream at a time mandatory | **P0** | `drafted` — protocol and compile/link evidence complete; physical iPad/Ring validation pending (`ring-webrtc.md` sections 5-8) |
| Two-way talk | WebRTC audio send track from iPad mic + speaker-activate message | yes — same evidence | moderate — audio encode/decode CPU | **P0** | `drafted` — same spike dependency; Home Assistant treats Ring audio as full-duplex, so the idiomatic implementation is a mic-backed RTCAudioTrack |
| Motion/ding event history | `doorbots/history` paginated metadata | yes | trivial | **P0** | `implemented` fixture-tested incl. expiry/dedup; live read pending |
| Recorded clip playback | per-event VOD signed URL fetch, then HLS/mp4 playback in AVPlayer — **no transcoding needed, Ring serves playable mp4/HLS directly** | yes, **if plan allows** — owner subscription flags ambiguous | low — hardware H.264 playback | **P0** "if his plan allows" | `drafted` — first read-only playback probe will settle plan reality; playback itself is native AVPlayer, cheap |
| Siren on/off (Front, Conservatory) | `siren_on`/`siren_off` POSTs | yes | trivial | **P0** (owner: "where supported" — and it is, on 2 of 3) | `implemented` fixture-tested with post-write lag suppression; live write requires owner approval — sensitive-device class |

### 3.2 Device features conditional on hardware the owner lacks

| Function | Wire path | Priority | Status |
|---|---|---|---|
| Floodlight/light control | `floodlight_light_on/off` | n/a today — no light-capable device in inventory | `implemented` capability-generated: appears automatically if a floodlight cam is added |
| Arm/disarm modes | Ring Alarm locations websocket/REST — requires Alarm base station | n/a — **no base station on the account** | `drafted` — honestly absent; do not build until hardware exists |
| Chime control (Downstairs Chime) | volume/tone/snooze settings over device REST | P2 | `drafted` |
| Privacy zones / motion zone editing | device settings PUTs | P2 | `drafted` — complex polygon editing UI; official-app territory |
| Motion sensitivity/schedules | device settings PUTs | P2 | `drafted` |
| Rich notifications / smart alerts (person/package detection filters) | subscription-dependent metadata in ding payloads | P2 | `drafted` — display-only where present |

### 3.3 Alerts while the app is in the foreground

The owner requirement: motion/ding alerts while the kiosk is on screen, no server.

Wire evidence: `ring-client-api` uses the FCM push-receiver library (`@eneris/push-receiver`) — a persistent connection to Google's FCM endpoint carrying Ring ding payloads. **iOS reality check**: on iPadOS there is no supported way to keep an arbitrary TCP socket alive in the background, but the kiosk use case only needs **foreground** delivery — while HOMEos is on screen (the wall-panel case) an app-hosted FCM-style connection or a `dings/active` poll are both viable. ring-client-api's on-camera polling (`getDevice`/`dings/active` every few seconds when events matter) is the fallback already implemented in HOMEos's event pipeline.

| Function | Wire path | A8 cost | Priority | Status |
|---|---|---|---|---|
| Foreground motion/ding delivery | `dings/active` polling (implemented) or persistent push-receiver socket while foregrounded | low at sane cadences | **P0-adjacent** — needed for "someone at the door" immediacy | `implemented` for polling; push-receiver socket `drafted` — CryptoKit/protobuf/MCS compile evidence positive in `ring-webrtc.md` section 7, but real registration/socket validation pending |
| Alert presentation while dashboard is up | app-side banner/tile highlight | — | P0 UX | `implemented` partially via event pipeline; dedicated alert UX `drafted` |

### 3.4 Account/app-level features — honest exclusions

| Function | Why excluded/limited | Status |
|---|---|---|
| Shared users / multi-account | account management, not control | excluded |
| Neighbours / Ring community | social feature | excluded |
| Geofence-based snooze | phone location; the iPad is stationary | excluded |
| Device pairing/onboarding to Wi-Fi | Bluetooth provisioning flow — out of scope for a wall panel | `drafted` future — devices arrive via the official app, then appear in HOMEos automatically |

---

## 4. Parity gaps in priority order

1. **P0 media path**: live view + two-way talk — compile/link evidence is now positive, but everything still hinges on physical iPad/Ring validation. If A8 can't sustain it, fallback honesty: snapshots + rapid refresh, documented evidence.
2. **P0 playback**: settle the subscription question with one read-only recording fetch; then implement the event-detail playback UI (AVPlayer, trivial) — the ring-media-ui worktree already contains a subagent's draft playback model (uncommitted, pending salvage review).
3. **P0 snapshot grid polish**: tiles already render snapshots; live-verification of the fetch path on real devices is the remaining gap.
4. **P1 foreground alert UX**: banner + tile highlight when dings arrive; polling cadence tuning for battery devices.
5. **P1 siren control UI**: exists in backend; the detail-sheet control surface is part of the same salvage work.
6. **P2**: chime control, motion settings display, rich-notification metadata display.

## 5. Open questions requiring live evidence (read-only unless noted)

1. Does a recording URL fetch succeed on the owner's account for a real recent ding? (settles the plan question — **read-only**)
2. What do the raw snapshot endpoints return for battery devices — periodic or event-only? (**read-only**)
3. Does the live-call signalling accept a client that never sends a stable video answer (pure probe), or does Ring cut the session — informs whether passive probing can measure stream parameters without hardware decode (**read-only**)
4. WebRTC media: resolution/bitrate actually negotiated on battery cameras — determines whether A8 hardware decode suffices (needs spike harness on real account — **read-only media receive**)
5. Siren write — owner approval required, sensitive-device class, last in line.
