# HOMEos feasibility research

**Date:** 2026-12-10  
**Branch:** `research/feasibility`  
**Target:** iPad mini 4 (A8, 2 GB RAM), iPadOS 15.8 maximum, deployment target iOS/iPadOS 15.0  
**Status:** source/documentation research complete enough to design the architecture; no live Tapo, Hive or Ring account/device has been tested yet.

This document is intentionally conservative. “Feasible” means a credible implementation path exists and has been validated against source code, official documentation or both. It does **not** mean the feature has been proven against the user's real devices.

## Classification legend

| Classification | Meaning |
|---|---|
| **Official API** | Documented and supported by the manufacturer/platform for third-party use. |
| **Supported local protocol** | Documented local interface intended for consumers or integrators. |
| **Community integration** | Widely used integration path with some platform/vendor acknowledgement, but no stable public specification. |
| **Reverse-engineered** | Derived by inspecting apps, network traffic or open-source implementations. Can break without notice and may carry terms-of-service risk. |
| **Not realistically available** | Technically impossible, impractical on the target hardware/OS, gated behind unavailable partnerships, or too costly/risky for this project. |

## Executive conclusions

| Ecosystem | Recommended HOMEos path | Native iPad feasibility | Bridge needed? | Main risks |
|---|---|---:|---:|---|
| TP-Link Tapo plugs/bulbs | Direct local reverse-engineered AES/KLAP client | **High** for KLAP and legacy `securePassthrough` | **No** | No public stable spec; firmware can migrate devices to TPAP; discovery needs local-network and multicast/broadcast permission; crypto/session bugs require real-device testing. |
| TP-Link Tapo cameras | Direct RTSP/ONVIF using the camera account configured in the Tapo app | **Medium**; control plane and video are separate | **No for control**, optional for video transcoding | RTSP playback is not supported by AVPlayer; battery cameras often lack RTSP; official streams depend on model/settings. |
| Hive | Direct cloud reverse-engineered Beekeeper API with AWS Cognito SRP | **Medium** | **No** | Undocumented API; complex SRP/device-registration flow; SMS 2FA recovery may require user interaction; polling only; unknown rate limits. |
| Ring | Baseline: reverse-engineered native client for account/device/media metadata plus optional local Node bridge for push and live video. Alternative: official private-app backend bridge if the user accepts developer onboarding and Ring Protect requirements. | **Medium** for REST/auth/media metadata; **low** for push/live WebRTC entirely in Swift | **Yes for full events/live view** | Unofficial APIs can break; FCM/WebRTC are substantial on iOS 15; recordings and official media access depend on subscription/encryption; official path requires a server backend and is mostly read-only for device configuration. |
| Home Assistant | Optional direct REST/WebSocket adapter to a user-run HA server | **High** | **No additional HOMEos bridge**; HA itself is the user's server | User must operate HA; access token/network reachability; background event delivery impossible while iPad app is suspended. |
| AI assistant | Provider-independent HTTPS tool-calling layer (OpenAI-compatible and Anthropic-shaped providers) | **High** as a cloud client | **No HOMEos bridge** | Requires internet and user-supplied provider key; no useful on-device LLM on A8/2 GB; safety confirmations must be deterministic rather than delegated to the model. |

The most important architectural consequence is unchanged: **Tapo and Hive can and should work with the optional bridge switched off. Ring is the only ecosystem where the bridge is technically justified for full functionality.**

---

# 1. TP-Link Tapo

## 1.1 Sources inspected

| Source | Commit/link inspected | Licence | How it was used |
|---|---|---|---|
| `python-kasa` | [`python-kasa/python-kasa`](https://github.com/python-kasa/python-kasa), shallow clone at `2f14d26` | GPL-3.0 | Protocol behaviour, discovery metadata, KLAP/session algorithms, model capability matrix. **Reference only; do not copy code or fixtures wholesale because of licence incompatibility risk.** |
| `plugp100` | [`petretiandrea/plugp100`](https://github.com/petretiandrea/plugp100), shallow clone at `ff6732a` | GPL-3.0 | Legacy `securePassthrough` corroboration. Reference only. |
| `tapo` Rust crate | [`mihai-dinculescu/tapo`](https://github.com/mihai-dinculescu/tapo), shallow clone at `d97dc99` | MIT | Request/response names, validation ranges, TPAP/SPAKE2+ evidence, camera API surface. Safe to use as a stronger implementation reference. |
| Kacper Serewiś write-up | [Reverse Engineering the TP-Link Tapo Protocol](https://kacperserewis.net/blog/reverse-engineering-tp-link-tapo) | public write-up | Independent explanation of the original RSA/AES `securePassthrough` flow. |
| TP-Link third-party compatibility FAQ | [TP-Link FAQ 4416](https://www.tp-link.com/kz/support/faq/4416/) and [community statement](https://community.tp-link.com/en/smart-home/forum/topic/815166) | vendor documentation | Confirms TP-Link now exposes an optional compatibility switch but still does not publish/guarantee a third-party API. |
| Home Assistant TP-Link docs | [TP-Link Smart Home integration](https://www.home-assistant.io/integrations/tplink/) | official HA docs | Confirms local control, credential requirements and camera account model. |

## 1.2 Vendor/API status

There is **no public end-user Tapo local API specification**. Historically TP-Link said the Tapo API was available only to official partners such as Alexa/Google. Newer firmware/app versions include a **Third-Party Compatibility** option, but TP-Link's own FAQ says:

- it is disabled by default;
- enabling it may reduce Tapo ecosystem security protections;
- third-party applications may need TP-Link account credentials;
- TP-Link does not guarantee functionality on third-party platforms.

Therefore Tapo support in HOMEos is classified as **community integration built on reverse-engineered protocols**, not an official API.

## 1.3 Discovery and transport facts verified from source

`python-kasa` discovery uses UDP broadcast datagrams on ports **9999**, **20002** and in some cases **20004**:

- port 9999 is the older Kasa/XOR discovery path;
- port 20002 is the relevant modern Tapo discovery path;
- the modern query is a versioned binary header containing an ephemeral RSA-2048 public key;
- encrypted discovery responses contain an AES key/IV encrypted to that public key;
- decrypted discovery metadata includes fields such as `device_type`, `device_model`, `mgt_encrypt_schm`, `encrypt_info`, `encrypt_type`, HTTPS support, HTTP port and login/protocol version;
- python-kasa uses that metadata to select XOR, AES/`securePassthrough`, KLAP or TPAP rather than guessing from model number.

This is a critical design lesson: **HOMEos should negotiate transport from discovery/login metadata, not hard-code one transport per model.**

### KLAP

Verified in [`kasa/transports/klaptransport.py`](https://github.com/python-kasa/python-kasa/blob/master/kasa/transports/klaptransport.py):

- KLAP v1 auth hash: `md5(md5(username) + md5(password))`.
- KLAP v2 auth hash: `sha256(sha1(username) + sha1(password))`.
- Authentication is a two-step local-seed/remote-seed handshake over HTTP and creates a `TP_SESSIONID` cookie.
- v1 and v2 validate different combinations of local seed, remote seed and auth hash; implementation must follow the version advertised/discovered.
- Session encryption derives:
  - a 16-byte AES key from `sha256("lsk" + local_seed + remote_seed + user_hash)[:16]`;
  - a 12-byte IV prefix and signed 32-bit sequence from `sha256("iv" + local_seed + remote_seed + user_hash)`;
  - a 28-byte signature prefix from `sha256("ldk" + local_seed + remote_seed + user_hash)[:28]`.
- Each encrypted command uses AES-CBC/PKCS7 with the sequence encoded into the IV. The message is prefixed by a SHA-256 signature over signature prefix + sequence + ciphertext. The sequence increments per request.
- iOS implementation therefore needs SHA-1, SHA-256, MD5, AES-CBC/PKCS7 and secure random bytes. These are available through CryptoKit/CommonCrypto/Security, though MD5 may require CommonCrypto or a small implementation depending on SDK visibility.

### Legacy `securePassthrough`

Verified in python-kasa/plugp100 and Kacper Serewiś's write-up:

- Client generates an RSA-1024 key pair.
- The public key is posted in a `handshake` request.
- The device returns a session cookie and an encrypted blob; decrypting it yields a 16-byte AES key and 16-byte IV.
- Subsequent JSON commands are AES-CBC/PKCS7 encrypted, base64 encoded and wrapped in a `securePassthrough` request.
- First login is `login_device`; after a token is returned, later commands go to `/app?token=...`.
- iOS implementation needs RSA key generation/encryption/decryption. Apple Security framework supports RSA keys, but exact padding and key-format behaviour must be tested carefully. RSA-1024 is obsolete cryptography, but it is dictated by the device protocol and used only for this local legacy handshake.

### TPAP

Verified in `tapo-rs` source:

- TPAP is the newer protocol family.
- Login uses SPAKE2+ on P-256 with SHA-256/HKDF-SHA256; requests/responses use AES-CCM.
- Discovery metadata advertises TPAP and passcode types.
- Setup-mode devices can use a default passcode derived from the device MAC.
- `tapo-rs` also notes variants it does not support.

**Scope decision:** implement TPAP detection and explicit unsupported-device diagnostics initially, but do not make full TPAP support part of the first working adapter. SPAKE2+/AES-CCM is substantially more work than KLAP and cannot be validated without a TPAP-only device. The user-facing workaround for affected firmware is TP-Link's Third-Party Compatibility option where available. TPAP can be a later adapter milestone if the user owns such a device.

## 1.4 Tapo feature feasibility

| Feature | Classification | Native feasibility | Decision for first implementation | Notes |
|---|---|---:|---|---|
| UDP discovery | Reverse-engineered | High | Implement, with manual IP fallback | Requires local-network permission and multicast/broadcast entitlement for broadcast traffic. Discovery response determines transport. |
| Plug power on/off | Reverse-engineered | High | Implement | `set_device_info` with `device_on`. |
| Plug state/device info | Reverse-engineered | High | Implement | `get_device_info`, plus component negotiation. |
| Energy monitoring on P110/P115 etc. | Reverse-engineered | High for models exposing component | Implement capability conditionally | Must inspect `component_nego`/fixture data; never expose energy capability on P100 just because P110 has it. |
| Bulb power/brightness | Reverse-engineered | High | Implement | Brightness range observed as 1-100. |
| Bulb HSV colour | Reverse-engineered | High for colour models | Implement | Hue 0-360, saturation 1-100; setting colour normally clears/sets colour temperature semantics as in `tapo-rs`. |
| Bulb colour temperature | Reverse-engineered | High for tunable/colour models | Implement | Typical 2500-6500 K but use `color_temp_range` from device info rather than hard-coding. |
| Light effects/presets | Reverse-engineered | Medium | Read/list initially; apply only after real-device validation | L530/L920 fixtures show different effect/preset shapes. Models and firmware versions differ. |
| Light-strip segment effects | Reverse-engineered | Medium/low initially | Defer | Complex model-specific capability. |
| Plugs/bulb schedules/countdown | Reverse-engineered | Medium | Defer unless brief requires early | API names are known, but local schedule semantics need device validation. |
| Hub children/TRVs/sensors | Reverse-engineered | Medium | Defer | python-kasa has fixtures, but this expands scope well beyond initial plugs/bulbs. |
| Camera control commands (pan/presets/privacy etc.) | Reverse-engineered | Medium | Defer except basic device metadata | Camera control API is distinct camelCase/nested JSON surface. |
| Camera live video via official RTSP/ONVIF | Supported local protocol for many wired models | Medium | Design as separate camera stream capability | Requires user-created camera account in Tapo app. Not all models support it, especially battery models. |
| TPAP-only newest devices | Reverse-engineered | Medium but high effort | Detect/report unsupported initially | Needs SPAKE2+/AES-CCM implementation and real hardware. |
| Cloud Tapo control | Reverse-engineered/partner-gated | Low priority | Do not implement | Violates local-first goal and duplicates local control. |

## 1.5 Model/capability facts useful for fixtures

The inspected fixture corpus shows why capabilities must be negotiated rather than inferred only from product family:

- **L530** exposes colour, colour temperature, presets and light effects.
- **L510** is dimmable white only; its colour temperature range is effectively fixed at 2700 K.
- **L920** light strip exposes colour plus strip/segment effect components.
- **P100** exposes basic plug state and no energy monitoring component.
- **P110** exposes energy monitoring components such as `get_current_power`, `get_energy_usage` and protection features.
- Component lists use identifiers such as `brightness`, `color`, `color_temperature`, `light_effect`, `energy_monitoring`, `power_protection`, `preset`, `segment_effect` and `tpap`.

## 1.6 Tapo licensing and fixture policy

`python-kasa` and `plugp100` are GPL-3.0. They are excellent references but copying their code or large fixture corpus into this repository could create licensing obligations/incompatibility. Policy:

1. Implement HomeCore independently from protocol facts and cross-check behaviour against multiple sources.
2. Prefer MIT-licensed `tapo-rs` source when a direct implementation reference is needed.
3. Create small, clearly labelled synthetic JSON fixtures in HOMEos rather than vendoring the GPL corpora.
4. Fixture files must state whether they are synthetic, anonymised upstream data, or captured from a real device with secrets removed.

---

# 2. Hive

## 2.1 Sources inspected

| Source | Commit/link inspected | Licence | How it was used |
|---|---|---|---|
| `pyhive-integration` / `apyhiveapi` | [`Pyhass/Pyhiveapi`](https://github.com/Pyhass/Pyhiveapi), shallow clone at `2cba27f` | MIT | Beekeeper endpoints, Cognito flow, token refresh, polling/cache behaviour, product shapes, fixture shape. |
| Home Assistant Hive integration docs | [home-assistant.io/integrations/hive](https://www.home-assistant.io/integrations/hive/) | official HA docs | Confirms cloud-polling classification, supported entity types, owner/2FA requirements. |
| AWS Cognito SRP examples/docs | AWS Cognito `InitiateAuth` / `RespondToAuthChallenge` API references and AWS sample implementations | official AWS docs | Confirms standard-ish Cognito SRP operations, though Hive-specific wrapping is undocumented. |
| `attaswift/BigInt` | [`attaswift/BigInt`](https://github.com/attaswift/BigInt), shallow clone at `96fb3b1` | MIT | Validates pure-Swift modular exponentiation for the SRP implementation. |

## 2.2 Vendor/API status

Hive does **not** publish a public developer API. The practical integration path is the undocumented cloud API used by the Hive app/webapp, commonly rooted at:

`https://beekeeper.hivehome.com/1.0`

Home Assistant's Hive integration is official Home Assistant code but uses the community `pyhiveapi` library and is classified as **cloud polling**. Therefore HOMEos Hive support is **reverse-engineered/cloud**, not official.

Important account constraints confirmed by Home Assistant documentation:

- the credentials should belong to the Hive account owner;
- shared/secondary users may not work;
- 2FA must be enabled for the integration flow;
- SMS 2FA may be needed during initial device registration and again if remembered-device auth fails.

## 2.3 Endpoints and auth facts verified in pyhive

Observed Beekeeper endpoints include:

- `/cognito/login`
- `/cognito/refresh-token`
- `/nodes/all?products=true&devices=true&actions=true`
- `/nodes/{productType}/{id}` for product mutations
- `/devices`, `/products`, `/actions`
- holiday-mode, weather and long-lived-token-related endpoints

Requests use bearer-token authorization and a Hive-like user agent. A single `/nodes/all` response carries the majority of home state, which is efficient for an iPad app.

### Cognito/SRP flow

The pyhive implementation performs AWS Cognito user-pool SRP authentication rather than a simple password POST:

1. Fetch Hive SSO page data and extract `UPID`, `CLIID`, `REGION` values.
2. Normalize username lowercase because Cognito treats usernames case-sensitively.
3. Generate random 128-byte client ephemeral `a`; compute public `A = g^a mod N` using the Cognito SRP group.
4. Start `USER_SRP_AUTH`/`DEVICE_SRP_AUTH` through Cognito.
5. Respond to `PASSWORD_VERIFIER` with timestamped HMAC proof derived using:
   - large integer modular arithmetic,
   - SHA-256,
   - HKDF with info string `Caldera Derived Key`,
   - pool-ID-specific password hashing.
6. Handle `SMS_MFA` interactively when challenged.
7. Register/confirm a remembered device when `NewDeviceMetadata` is returned; persist `deviceGroupKey`, `deviceKey` and `devicePassword` securely.
8. Use remembered-device SRP on later logins where possible.
9. Refresh tokens using Cognito `REFRESH_TOKEN_AUTH`; pyhive refreshes at about 90% of token lifetime and falls back to login on refresh failure.

Implementation implication: `BigInt` is a viable dependency because it is pure Swift, supports iOS 12+ and provides modular exponentiation (`power(_:modulus:)`). This avoids porting a large AWS SDK to iOS 15.

### Polling and consistency behaviour

pyhive's polling layer is informative:

- minimum scan interval is 15 seconds by community convention, not an official published Hive rate limit;
- token refresh occurs before fetching devices;
- `/nodes/all` is the main state read;
- auth errors trigger token refresh/re-login retry with backoff;
- Hive sometimes omits normally present state keys, so pyhive carries forward selected required keys for a limited number of consecutive polls;
- schedule writes are verified by re-reading state because Hive can return success/echo without storing the requested schedule.

HOMEos should use a conservative default (30-60 seconds unless user-triggered) and always distinguish fresh cloud state from cached state.

## 2.4 Hive feature feasibility

| Feature | Classification | Native feasibility | Decision | Notes |
|---|---|---:|---|---|
| Username/password login with SMS 2FA | Reverse-engineered | Medium | Implement interactively | Cognito SRP is feasible but complex. Never log codes/passwords. |
| Remembered-device login | Reverse-engineered | Medium/high | Implement after first-login baseline | Critical to avoid repeated SMS prompts. Store device keys in Keychain. |
| Token refresh | Reverse-engineered over documented Cognito primitives | High once SRP works | Implement | Refresh token rotation/expiry must be persisted atomically. |
| Whole-home state fetch | Reverse-engineered | High | Implement | `/nodes/all` fixture gives strong shape evidence. |
| Heating current/target temperature | Reverse-engineered | High | Implement | Fixture supports heating and TRV products. |
| Heating mode `SCHEDULE`/`MANUAL`/`OFF` | Reverse-engineered | High | Implement with confirmation gates for changes | Write through `/nodes/{type}/{id}` and verify state. |
| Heating boost on/off | Reverse-engineered | High | Implement | Validate target and positive duration. |
| Hot water mode and boost | Reverse-engineered | High | Implement | Same mutation pattern, different state shape. |
| Heating/TRV schedules | Reverse-engineered | Medium/high | Implement carefully after basic control | Hive accepts whole-week replacement; slots use lowercase weekday keys, minute offsets and `target`/`status` values. Must verify after write. |
| Hive plugs/lights/sensors | Reverse-engineered | Medium/high | Optional after heating core | The brief prioritises heating/hot water. Capability model can represent them later. |
| Heat on Demand | Reverse-engineered | Medium | Defer/optional | Requires careful semantics. |
| Real-time push events | Not realistically available | Low | Do not design around it | Hive integration is cloud polling; no public push channel found. |
| Local control of heating | Not realistically available | Low | Do not implement | Hive hub protocol is not documented; cloud dependency remains. |

## 2.5 Hive fixture facts

The inspected anonymised pyhive fixture (`src/data/data.json`) has:

- top-level `original` and `parsed` sections;
- parsed keys including `user`, `status`, `alerts`, `media`, `products`, `devices`, `holidayMode`, `security`, `actions`, `homes`;
- 17 products, 18 devices and 4 actions;
- product types including `activeplug`, `colourtuneablelight`, `contactsensor`, `heating`, `hotwater`, `motionsensor`, `sense`, `trvcontrol`, `tuneablelight`, `warmwhitelight`;
- device types including `hub`, `thermostatui`, `boilermodule`, `trv`, plugs, lights and sensors.

The MIT licence makes this fixture much safer to use as a reference than the Tapo GPL corpus. If copied/adapted, include attribution and the MIT licence text.

---

# 3. Ring

Ring requires the most nuanced decision because there are now **two credible but imperfect paths**.

## 3.1 Sources inspected

| Source | Commit/link inspected | Licence | How it was used |
|---|---|---|---|
| `ring-client-api` | [`dgreif/ring`](https://github.com/dgreif/ring), shallow clone at `356655a` | MIT | Unofficial auth/session/device/media/push/live-view implementation and fixtures. |
| `ring-mqtt` | [`tsightler/ring-mqtt`](https://github.com/tsightler/ring-mqtt), shallow clone at `59aab41` | MIT | Production bridge architecture lessons, especially use of go2rtc/ffmpeg-style streaming. |
| Ring Partner API docs | [Ring Partner API](https://developer.amazon.com/docs/ring/api-documentation.html), [private apps](https://developer.amazon.com/docs/ring/publish.html#private-use-apps), [configure](https://developer.amazon.com/docs/ring/configure.html) | official Ring/Amazon docs | Current official API capabilities and constraints. |
| Home Assistant Ring integration docs/source | [Home Assistant Ring](https://www.home-assistant.io/integrations/ring/) | official HA docs | Confirms practical community support boundaries and subscription caveats. |

## 3.2 Official Ring Partner/private-app API

The official Ring developer platform has changed materially. It now documents:

- OAuth 2.0 account linking;
- device discovery/capabilities/status/configurations;
- webhook events for motion, ding/button press, device online/offline and lifecycle events;
- event history;
- WHEP live video sessions;
- an RTSP-over-TLS bridge;
- MP4 media clips;
- image snapshots;
- private-use apps for personal integrations.

This is excellent news long-term, but it is not a drop-in native iPad solution.

### Official-path constraints

1. **Server-to-server requirement:** Ring explicitly warns that requests to `https://api.amazonvision.com` and `https://oauth.ring.com` must be made server-to-server from the Partner App Backend. Browser-initiated requests are blocked by CORS. A native iPad-only client is therefore not the intended architecture.
2. **Developer onboarding:** the user must create a private app in the Amazon/Ring developer portal and allowlist Ring accounts. Private apps bypass certification but are limited to 10 Ring accounts.
3. **Ring Protect/trial requirement:** private app documentation says a Ring Protect plan such as Basic, or a Ring trial, is required. Staging users likewise need a protection plan/trial for cloud features on tested devices.
4. **Webhooks need public HTTPS:** webhook endpoints must be publicly accessible from Ring's servers, use TLS 1.2+, respond within 5 seconds and verify HMAC signatures. A LAN-only bridge cannot receive them directly without a tunnel or additional cloud relay.
5. **Mostly read-only device control:** the documented device endpoints are primarily discovery/status/capability/configuration reads plus media operations. Camera settings are generally not writable through the public partner API; some output actions such as chime audio playback exist. This is fine for events/media but not a full replacement for every unofficial control.
6. **Encryption:** if end-to-end encryption is enabled, video requests may succeed but return encrypted content the app cannot read.
7. **US/device availability caveats:** parts of the developer documentation currently note US-located device support constraints.

### Official RTSP/WHEP details relevant to HOMEos

The official RTSP bridge is real and useful server-side infrastructure:

- RTSPS endpoint pattern: `rtsps://video.rtsp.amazonvision.com:322/v1/devices/<device_id>/stream`
- authentication uses the OAuth access token, preferably in `X-Auth-Token`; FFmpeg may require `?token=` because long user-info credentials are truncated;
- only TCP-interleaved RTP over the TLS connection is supported;
- clients must call `SETUP` per media track;
- GStreamer and FFmpeg are confirmed suitable clients;
- tokens expire, so long-running sessions need proactive refresh/reconnect;
- SDP must be inspected rather than assuming codecs.

WHEP is recommended by Ring for browser/mobile apps, but implementing a WebRTC/WHEP client natively on iOS 15 is still a significant dependency and runtime burden on A8. A local bridge using FFmpeg remains simpler and more reliable.

### Official-path conclusion

The official private-app API is **credible and strategically important**, especially as a fallback if unofficial APIs break. However:

- it does not remove the need for a bridge/server;
- it may cost money through Ring Protect;
- it requires developer onboarding;
- real-time events need a public webhook endpoint or polling;
- it does not obviously provide broad device control.

Therefore it should be documented as an **optional alternate Ring backend**, not the default dependency for HOMEos's first implementation.

## 3.3 Reverse-engineered `ring-client-api` path

The unofficial client remains the best no-extra-cost baseline because it implements the same mobile-app mechanisms used by existing community integrations.

Verified implementation details:

- OAuth token endpoint: `https://oauth.ring.com/oauth/token`
- unofficial client uses the Android client identity and `password`/`refresh_token` grants;
- 2FA is supplied through `2fa-support` and `2fa-code` headers;
- a hardware ID is generated/persisted and sent in auth/session requests;
- session initialisation posts device metadata to `https://api.ring.com/clients_api/session`;
- device list endpoint: `GET https://api.ring.com/clients_api/ring_devices`;
- location/device/event/history endpoints live under `clients_api`, `devices/v1`, `app_api` and related hosts;
- API version 11 is used in the current client;
- refresh tokens rotate and must be persisted whenever `onRefreshTokenUpdated` fires;
- auth promises are invalidated shortly before access-token expiry;
- refresh tokens are wrapped in a base64 JSON structure containing `rt`, hardware id `hid` and push-notification credentials `pnc`.

### Push events

Ring motion/ding notifications are not ordinary polling events in the mature client. `ring-client-api` uses `@eneris/push-receiver` and Android Firebase Cloud Messaging registration:

- it registers an FCM token back to Ring using `PATCH clients_api/device` with metadata `pn_service: fcm`;
- notifications are then normalized into doorbell/motion event streams;
- source comments warn that TCP/5228 and `mtalk.google.com` must be reachable;
- duplicate initial messages are ignored during the first two seconds after connect.

Implementing FCM push-receiver semantics natively in Swift is theoretically possible but not justified for this project. It is a strong technical reason for the optional LAN bridge.

### Live view

`ring-client-api` contains two live-view implementation layers:

1. newer/simple SDP exchange against `https://api.ring.com/integrations/v1/liveview/start` and `/end` using `protocol: webrtc`;
2. mature streaming connection using a signalling socket ticket from the Ring app API and a WebRTC implementation (`werift`).

The mature `StreamingSession` pipes RTP packets into FFmpeg through SDP/UDP loops. Default video handling can copy the video codec rather than transcode it, while audio may be transcoded to AAC. This is exactly the sort of complexity that should remain in Node on the bridge rather than be reimplemented prematurely in Swift.

`ring-mqtt` independently validates this architecture: it uses `ring-client-api` plus `go2rtc` as a streaming engine, exposes live streams and event playback through RTSP, supports on-demand startup/shutdown, snapshots and low-latency viewing, and has a changelog full of real-world streaming reliability work.

## 3.4 Ring feature feasibility matrix

| Feature | Unofficial/native classification | Official API classification | Native Swift feasibility | HOMEos baseline decision |
|---|---|---|---:|---|
| Email/password auth with 2FA | Reverse-engineered | Official OAuth account linking, but backend-mediated | Medium | Implement native interactive auth for unofficial path; never store password after token acquisition. |
| Refresh token rotation | Reverse-engineered | Official OAuth refresh | High | Implement central token persistence/refresh; treat rotation as normal. |
| Device/location listing | Reverse-engineered | Official | High | Native REST decoding feasible. |
| Camera health/battery/connectivity | Reverse-engineered | Official status/capabilities | High | Expose conditionally per model. |
| Motion/ding events | Reverse-engineered FCM push | Official public webhooks | Low natively | Bridge baseline; optionally poll event history when bridge absent. |
| Snapshots | Reverse-engineered endpoint | Official image snapshot flow, subscription gated | Medium/high | Native request/fetch for unofficial path; exact freshness/frequency needs real-device validation. |
| Recorded event list/history | Reverse-engineered | Official event history, subscription gated | High for metadata | Native metadata listing feasible; playback/download through authenticated URL or bridge. |
| Recording playback/download | Reverse-engineered | Official MP4 media clips, subscription/encryption caveats | Medium | Native download/play of MP4 may work; bridge can proxy/transcode if needed. |
| Live view | Reverse-engineered WebRTC | Official WHEP/RTSPS, backend/subscription gated | Low for robust native A8 playback | Bridge baseline. Expose HLS or another AVPlayer-compatible local stream to the app. |
| Camera light/siren controls | Reverse-engineered | Mostly absent/limited in official partner surface | Medium | Defer; sensitive/safety controls need confirmation gates anyway. |
| Motion/settings writes | Reverse-engineered | Mostly read-only official configurations | Medium | Defer; not core brief requirement. |
| End-to-end encrypted video | Not realistically available | Officially acknowledged unreadable | Low | Detect/report unsupported rather than failing mysteriously. |

## 3.5 Recommended Ring baseline architecture

The research-backed baseline is:

- **Native Ring adapter** in HomeCore:
  - interactive username/password/2FA login;
  - refresh-token persistence/rotation;
  - location/device discovery;
  - camera state/health/battery;
  - snapshot/recording metadata where feasible;
  - explicit degraded mode when the bridge is absent.
- **Optional local bridge** for:
  - continuous FCM motion/ding ingestion;
  - storing missed events while the iPad is suspended;
  - establishing Ring WebRTC sessions;
  - producing an iPad-playable local HLS stream (H.264/AAC) or snapshot JPEGs;
  - authenticated LAN HTTP/WebSocket API consumed by the native Ring adapter.
- **Future optional official backend mode**:
  - same bridge process could authenticate through the official private-app flow and use official RTSPS/media/history endpoints;
  - this should be modular rather than a rewrite;
  - do not require it because it may impose subscription/developer setup costs.

This satisfies the user's hard requirement: **Tapo and Hive work fully with the bridge off; Ring degrades honestly rather than pretending native push/live video are simple.**

---

# 4. Home Assistant

## 4.1 Status

Home Assistant is the lowest-risk integration because its REST and WebSocket APIs are official, documented and locally controllable.

Relevant official docs:

- [REST API](https://developers.home-assistant.io/docs/api/rest/)
- [WebSocket API](https://developers.home-assistant.io/docs/api/websocket/)
- [Long-lived access tokens](https://developers.home-assistant.io/docs/auth_api/#long-lived-access-token)

## 4.2 API facts

### WebSocket

- Connect to `/api/websocket`.
- Server sends `auth_required`.
- Client sends `auth` with an access token.
- Server replies `auth_ok` or `auth_invalid`.
- Commands use incrementing numeric ids.
- Supported message types include `subscribe_events`, `subscribe_trigger`, `call_service`, `get_states`, `get_config`, `get_services` and ping/pong.

### REST

- Bearer token auth, normally a long-lived access token created in the HA profile UI.
- Useful endpoints include `/api/`, `/api/config`, `/api/states`, `/api/services/<domain>/<service>`, `/api/events` and history endpoints.
- REST is suitable for initial state and command execution; WebSocket is better for continuous state updates.

## 4.3 Feasibility table

| Feature | Classification | Native feasibility | Decision |
|---|---|---:|---|
| Long-lived token auth | Official API | High | Implement. Token in Keychain, never in files/logs/AI context. |
| Initial entity/state sync | Official API | High | Implement via WebSocket `get_states` or REST `/api/states`. |
| Service calls | Official API | High | Implement generic but schema-aware service-call command mapping. |
| Event subscription | Official API | High while foreground | Implement WebSocket subscription. |
| Background event ingestion | Not realistically available on iPad directly | Low | Do not promise; iPad app is suspended. HA remains authoritative and events can be re-fetched. |
| TLS/private CA | Officially possible but deployment-specific | Medium | Configuration option; validate with user server. Avoid insecure plaintext default. |
| Using HA as a fallback for difficult devices | Supported integration pattern | High | Document as optional escape hatch, not a mandatory dependency. |

---

# 5. AI/provider feasibility

## 5.1 Sources and API shape

OpenAI-compatible and Anthropic APIs both support the required conceptual loop:

1. client supplies tool schemas;
2. model returns structured tool-use requests;
3. client executes tools locally;
4. client returns tool outputs;
5. loop continues until final natural-language answer.

The exact wire formats differ:

- OpenAI-style tools generally use `type: function`, JSON-schema-like `parameters`, `tool_calls` and `tool` messages;
- Anthropic uses `tools` with `input_schema`, `tool_use` content blocks, `tool_result` responses and `stop_reason`/`stop_sequence` semantics.

Therefore the provider abstraction should normalize a small internal representation rather than leak either vendor shape through HomeCore.

## 5.2 Feasibility table

| Feature | Classification | Feasibility on iPadOS 15/A8 | Decision |
|---|---|---:|---|
| Cloud OpenAI-compatible chat/tool calling | Official API for whatever provider the user configures | High | Implement provider protocol. No vendor key in repo. |
| Anthropic tool calling | Official API | High | Implement as second provider shape or adapter. |
| Streaming model output | Official API | Medium | Optional; not needed for correct tool execution. |
| Structured/strict tool schemas | Official API | High | Use constrained schemas generated from capabilities. |
| On-device LLM | Not realistically available | Low | Do not attempt. A8/2 GB/iOS 15 cannot provide a good modern local LLM experience. |
| Natural-language multi-device command execution | Application design | High | Implement deterministic planner around tool calls; require confirmation for sensitive/bulk actions. |
| Home/event summaries | Application design | High | Provide compact state snapshots; truncate/aggregate event history. |
| Credential privacy | Application design | High | AI context contains device names/capabilities/states only; never tokens, passwords, exact secrets or key material. |

## 5.3 Safety findings

Sensitive operations cannot rely on model judgement. HomeCore must classify tools/actions deterministically:

- heating mode/setpoint/schedule changes;
- hot-water changes;
- anything security/alarm/camera-privacy related;
- siren/lighting flashes that could alarm occupants;
- bulk actions affecting many devices;
- deletion/reset/reboot-like operations.

These return a pending confirmation object rather than executing immediately. The confirmation token should be short-lived, bound to exact command payloads and incapable of being forged by model text.

---

# 6. iPadOS 15, A8 and TrollStore constraints

## 6.1 Local network privacy and discovery

Apple [TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) is decisive:

- iPadOS 14+ local-network privacy applies.
- `NSLocalNetworkUsageDescription` is required in the app `Info.plist`.
- outgoing TCP connections and UDP unicast/broadcast/multicast to LAN addresses require local-network access;
- receiving UDP broadcast/multicast also requires access;
- UDP broadcast/multicast on iOS additionally requires `com.apple.developer.networking.multicast`;
- the first local network operation may be denied while the permission prompt is shown, so networking code must retry/wait gracefully;
- apps in the background cannot trigger the permission prompt usefully.

Consequences for HOMEos:

1. Tapo broadcast discovery needs the multicast entitlement in the fake-signed entitlements.
2. Manual-IP Tapo control still needs local network permission, but not multicast entitlement for ordinary unicast commands.
3. The app should support manual IP/hostname entry and cached device IPs so discovery is an enhancement, not a hard dependency.
4. TrollStore's ability to preserve arbitrary entitlements makes this feasible, but it must be verified on the physical iPad.

## 6.2 Background execution and events

An iPadOS app is normally suspended in the background. Persistent WebSockets, polling loops and camera streaming cannot be relied upon once suspended. TrollStore does not magically make normal app lifecycle rules disappear, and using private backgrounding hacks would be fragile and out of scope.

Architecture consequences:

- foreground/resume refresh hooks are mandatory;
- adapters must reconnect with backoff rather than assume permanent sockets;
- persistence must distinguish last-known cached state from fresh state;
- the optional bridge is the right place to continuously capture Ring events if the user cares about missed events;
- when the app returns to foreground it can ask the bridge/core database what happened.

## 6.3 A8 video and memory constraints

The iPad mini 4 uses an A8 with 2 GB RAM.

Relevant constraints:

- no HEVC hardware decode on A8; HEVC is software-only and likely choppy/power-hungry;
- H.264 is the practical codec target for live camera streams;
- even if Apple's format support tables list high-resolution H.264 playback, multiple concurrent camera streams, high bitrates and software scaling can still overwhelm the device;
- memory pressure/jetsam is a real concern in 2 GB RAM;
- image snapshots and video players/decoders should be lazy-loaded and torn down aggressively.

Architecture consequences:

- camera grid should prefer snapshots or one active low-resolution H.264 stream;
- bridge should transcode/transmux to H.264/AAC HLS at conservative resolution/bitrate when needed;
- never decode multiple streams just to display thumbnails;
- core networking/persistence must remain lightweight and avoid large in-memory history.

## 6.4 RTSP playback on iOS 15

AVPlayer does not directly support RTSP. It is oriented around HTTP progressive download/HLS and file-like assets.

Options assessed:

| Option | iOS 15 compatibility | Feasibility | Assessment |
|---|---:|---:|---|
| AVPlayer direct RTSP | No | Not available | Reject. |
| MobileVLCKit | Claims old-iOS support | Medium | Works as a playback dependency but is large/binary-heavy and not ideal for a lightweight backend-first package. Frontend can evaluate later. |
| FFmpeg/custom VideoToolbox | Yes with effort | Medium/low | Powerful but complex, large and easy to get wrong on A8. |
| `IPCamKit` pure Swift | No; requires newer OS/Swift | Low | Attractive design but not compatible with hard iOS 15 requirement. |
| `swift2rtc`/other pure Swift experiments | Unclear | Medium/low | Needs deeper validation before committing. |
| Bridge RTSP/WebRTC → HLS | Yes | High operationally | Best initial path for Ring and optional fallback for Tapo cameras. Latency is seconds rather than sub-second, but reliability matters more. |

**Decision for architecture:** HomeCore should expose stream metadata/capabilities, not a custom video decoder. The bridge should provide an AVPlayer-compatible HLS URL for Ring. Tapo camera RTSP can remain a frontend integration decision, with optional bridge transcoding documented as a fallback.

## 6.5 Swift/concurrency/platform APIs

- Swift async/await, `AsyncStream` and Combine are available on iOS 15.
- Observation framework is iOS 17+ and must not be used.
- `URLSessionWebSocketTask` is available on iOS 15 and suitable for Home Assistant/bridge WebSockets.
- Network.framework can be used for UDP discovery and reachability, but should sit behind protocols for testability.
- Keychain/Security, AVFoundation and UIKit integrations must be behind protocols with in-memory/fake implementations for tests.

## 6.6 SQLite/GRDB

GRDB is a strong fit:

- mature SQLite wrapper;
- iOS 13+ support in current versions;
- MIT licence;
- works as a Swift package;
- migrations, transactions and observation support are useful but observation must not leak iOS-17-only APIs.

Use SQLite for devices, room assignments, state cache, event history, adapter health and settings. Do not store credentials in SQLite.

## 6.7 Keychain and TrollStore signing

This is a subtle but important finding.

Apple Keychain access normally derives from the app's code signature/application identifier. A completely unsigned binary can fail keychain operations with missing-entitlement errors. TrollStore, however, preserves arbitrary entitlements when fake-signing/installing IPAs, and TrollStore's own documentation explicitly recommends fake-signing with `ldid` plus desired entitlements.

Therefore the TrollStore build script should not merely strip signing and zip an unsigned `.app`. It should:

1. build with Xcode signing disabled;
2. copy the `.app` into `Payload/`;
3. generate/embed minimal entitlements including application identifier/keychain access and multicast networking as needed;
4. fake-sign executables/frameworks with `ldid` or `codesign` ad hoc where appropriate;
5. package as `.ipa`/`.tipa`;
6. document that Keychain, local-network permission and multicast discovery must be smoke-tested on the physical iPad.

This must be validated on the real device. Simulator success does not prove TrollStore keychain behaviour.

## 6.8 TrollStore installation compatibility

iPadOS 15.8 is inside TrollStore's supported CoreTrust version range, but installation method depends on exact hardware/version. Current community guidance for A8(X) iPads is nuanced:

- TrollInstallerX direct support for A8 devices is limited to iOS 14.0-15.1;
- A8 iPads on 15.7.2-15.8.6 are generally directed to TrollMisaka or TrollRestore;
- 15.8.7-15.8.8 use TrollRestore;
- TrollMisaka is documented as unreliable, while TrollRestore requires a computer and temporarily disabling Find My.

This is not a HOMEos code blocker because the user already plans to use TrollStore, but it is a deployment risk worth recording.

## 6.9 Xcode and simulator reality

Apple's Xcode 26 release notes/support table confirm:

- Xcode 26 supports deployment targets beginning at iOS 15;
- Xcode 26 supports on-device debugging on iOS 15+;
- Xcode 26 can use iOS 15+ simulator runtimes;
- Xcode 27 still accepts iOS 15 deployment targets but drops iOS 15/16 device and simulator debugging support.

The local machine currently has an Xcode license/admin blocker: `swift build` and `swift test` can run through the toolchain, but local `xcodebuild` validation is blocked until the user accepts the Xcode license with administrator privileges. CI can still validate compilation once configured.

For CI, the honest validation target is:

- compile for `generic/platform=iOS` with `IPHONEOS_DEPLOYMENT_TARGET=15.0`;
- run package tests on macOS;
- optionally run tests on the newest available iOS simulator;
- do not claim iOS 15 runtime validation until a physical iPad mini 4 test occurs.

---

# 7. Dependency feasibility

| Dependency | Purpose | iOS 15 compatible? | Licence | Recommendation |
|---|---|---:|---|---|
| GRDB.swift | SQLite persistence | Yes; current docs state iOS 13+ | MIT | Use, pinning a stable version at implementation time. |
| attaswift/BigInt | Hive Cognito SRP modular arithmetic | Yes; iOS 12+ per package metadata | MIT | Use. Small and focused. |
| CryptoKit/CommonCrypto/Security | Hashes, AES, RSA, randomness, Keychain | Yes | system | Use system APIs behind protocols. Validate MD5/AES-CBC/RSA details on both macOS and iOS builds. |
| stasel/WebRTC | Native WebRTC | claims iOS 15+ | BSD-like | Do not use initially; heavy dependency and poor fit for A8/bridge-first design. Revisit only if direct WHEP becomes necessary. |
| MobileVLCKit | RTSP playback | broad legacy support | LGPL/VLC ecosystem | Frontend choice later, not a HomeCore dependency. Binary size/linking burden is significant. |
| Node.js ring-client-api | Ring bridge | Node, not iOS | MIT | Use in optional bridge. Current main package metadata expects modern Node (^22.19/^24/^26); installed Node 24.4.1 is suitable. Pin exact stable version at implementation time. |
| `@eneris/push-receiver` | FCM push ingestion in bridge | Node dependency of ring-client-api | check before implementation | Let ring-client-api manage it rather than integrating directly if possible. |
| FFmpeg | Ring video transmux/transcode in bridge | bridge host dependency | LGPL/GPL depending build | Use externally installed binary or documented dependency. Prefer copying H.264 video and transcoding only audio to AAC. |
| go2rtc | streaming gateway alternative | bridge host dependency | MIT | Strong proven alternative inspired by ring-mqtt, but adds operational complexity. Evaluate during bridge implementation; do not bundle blindly. |

No dependency should use `latest` or floating versions. Exact pins belong in `Package.swift`/package-lock files once implementation begins.

---

# 8. Risk register

| Risk | Severity | Likelihood | Mitigation |
|---|---:|---:|---|
| Tapo firmware forces TPAP and disables older local transports | High | Medium/rising | Detect TPAP clearly; document Third-Party Compatibility; implement TPAP later if user hardware requires it. |
| Tapo broadcast discovery blocked by entitlement/router/network isolation | Medium | Medium | Manual IP fallback, cache last IPs, retry discovery, clear setup docs. |
| RSA/AES/KLAP implementation bugs | High | Medium | Fixture/unit vectors, small transport tests, CLI against real device before UI. |
| GPL contamination from python-kasa/plugp100 | Medium | Medium if careless | Clean-room implementation; use MIT tapo-rs for direct reference; create synthetic fixtures. |
| Hive undocumented API changes | High | Medium | Isolate adapter, versioned payload decoding, fixture tests, honest progress docs. |
| Hive SMS/2FA recovery requires user interaction | High | Medium | Implement remembered-device flow; clear re-authentication UI/CLI path; never pretend unattended recovery is guaranteed. |
| Hive rate limiting/account lockout | Medium | Unknown | Conservative polling, jittered backoff, single-flight refresh, cache responses. |
| Ring unofficial API breakage/token invalidation | High | Medium/high | Isolated adapter, persist rotating tokens, clear reauth path, bridge health status. |
| Ring FCM/WebRTC complexity exceeds bridge scope | High | Medium | Use mature ring-client-api and FFmpeg/go2rtc rather than reimplementing. Start with snapshots/events before live view. |
| Ring subscription or E2EE prevents recordings/video | Medium | User-dependent | Detect capabilities/errors; document requirement; do not fake support. |
| Ring official private-app onboarding is too burdensome | Medium | Medium | Keep it optional; baseline uses unofficial path. |
| iPad suspension misses events | Medium | Certain | Bridge captures Ring events; foreground resume refresh; persisted event history. |
| A8 memory pressure during video | High | Medium | H.264 only, one active stream, snapshot-first UI contract, low resolution/bitrate. |
| Keychain fails in TrollStore build | High | Unknown | ldid entitlements, physical-device smoke test, fallback encrypted-at-rest design only if absolutely necessary. |
| Local network permission denied | High | User-dependent | Clear error state/instructions; retry logic; manual cloud integrations still work. |
| iOS 15 runtime issue not caught by modern simulator | Medium | Medium | Deployment-target compile checks plus physical iPad validation before calling done. |
| AI prompt injection through device names/state text | Medium | Medium | Treat tool output as data, constrain schemas, deterministic confirmation gates, redact credentials/secrets. |
| Old Mac build thermals | Low/medium | Medium | Avoid redundant parallel builds, use targeted tests, CI for heavier validation. |

---

# 9. Research-backed decisions going into architecture

These are not final implementation details, but they should constrain `docs/architecture.md`:

1. **Adapter isolation is mandatory.** Tapo, Hive, Ring and Home Assistant must fail independently. No shared mutable auth/session state.
2. **Capabilities are evidence-driven.** Use component negotiation, fixture data and real model metadata; do not infer energy monitoring, colour or effects from product family alone.
3. **Tapo is direct/local.** Implement discovery + manual IP, KLAP first, legacy securePassthrough fallback, TPAP detection only in milestone 1.
4. **Hive is direct/cloud.** Implement Cognito SRP and token lifecycle natively. Poll conservatively and expose cloud staleness.
5. **Ring is split honestly.** Native REST/auth/media metadata where feasible; bridge for push/live view and missed events. Official private-app API is an optional future backend mode, not a prerequisite.
6. **Home Assistant is optional and official.** Implement after the direct adapters or in parallel once the adapter protocol stabilises.
7. **Bridge scope stays tiny.** LAN-only token-auth HTTP/WebSocket API, ring auth/event ingestion, snapshots, HLS live stream lifecycle. It is not a general home automation server.
8. **The app is foreground-centred.** Persistence and refresh-on-resume are first-class. No promise of background execution on iPad.
9. **Video is capability metadata plus external playback.** HomeCore does not decode video. Bridge outputs AVPlayer-compatible HLS; frontend chooses how to present it.
10. **Security boundaries are explicit.** Keychain for credentials; SQLite is not a secret store; AI never receives credentials; sensitive commands require typed confirmations.
11. **Licence hygiene matters.** Do not vendor GPL Tapo code/fixtures. MIT upstream fixtures may be adapted with attribution.
12. **Real-device validation gates completion.** Fixture-only success is useful but not proof. `docs/progress.md` must label what is unverified.

---

# 10. Open questions requiring the user's real devices/accounts

These cannot be resolved by more desk research:

1. Exact firmware/transport combinations on the user's Tapo devices (`KLAP v1`, `KLAP v2`, `securePassthrough`, TPAP-only).
2. Whether the user's Tapo devices respond to UDP broadcast discovery on their LAN/VLAN/router setup.
3. Whether the user's Tapo cameras expose RTSP/ONVIF and whether a camera account is configured.
4. Whether the user's Hive account is the owner account and how often Hive challenges the remembered device.
5. Exact Hive product types present in the user's home and their state/property shapes.
6. Whether the user's Ring account has 2FA enabled (expected), whether devices use E2EE/TAKE, and whether a Ring Protect subscription/trial is active.
7. Ring snapshot freshness and recording availability on the user's exact devices/subscription.
8. Whether Keychain and multicast entitlements behave correctly in the TrollStore-installed build on iPadOS 15.8.x.
9. Actual thermal/memory behaviour of HLS playback on the iPad mini 4.
10. Which AI provider the user wants to configure first.

---

# 11. Source inventory and reproducibility

Research clones were shallow and temporary under `/tmp/homeos-research/`; they may disappear. The durable facts are captured here. Exact upstream versions inspected:

| Repository | Short commit inspected | Licence observed |
|---|---|---|
| `python-kasa` | `2f14d26` | GPL-3.0 |
| `plugp100` | `ff6732a` | GPL-3.0 |
| `tapo-rs` | `d97dc99` | MIT |
| `pyhive` / `pyhive-integration` | `2cba27f` | MIT |
| `dgreif/ring` | `356655a` | MIT |
| `ring-mqtt` | `59aab41` | MIT |
| `attaswift/BigInt` | `96fb3b1` | MIT |

Additional web sources used:

- Apple TN3179 local network privacy: <https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy>
- Xcode release/system requirements: <https://developer.apple.com/documentation/xcode-release-notes/xcode-26-release-notes> and <https://developer.apple.com/xcode/system-requirements/>
- TrollStore README: <https://github.com/opa334/TrollStore>
- iOS jailbreak/TrollStore installation chart: <https://ios.cfw.guide/installing-trollstore/>
- TP-Link third-party compatibility FAQ: <https://www.tp-link.com/kz/support/faq/4416/>
- Home Assistant TP-Link integration: <https://www.home-assistant.io/integrations/tplink/>
- Home Assistant Hive integration: <https://www.home-assistant.io/integrations/hive/>
- Home Assistant REST/WebSocket developer docs: <https://developers.home-assistant.io/docs/api/rest/> and <https://developers.home-assistant.io/docs/api/websocket/>
- Ring Partner API: <https://developer.amazon.com/docs/ring/api-documentation.html>
- Ring private apps: <https://developer.amazon.com/docs/ring/publish.html#private-use-apps>
- Ring developer configuration: <https://developer.amazon.com/docs/ring/configure.html>
- Kacper Serewiś Tapo protocol write-up: <https://kacperserewis.net/blog/reverse-engineering-tp-link-tapo>

## Bottom line

The requested architecture is feasible, but only if it is honest about two things:

1. **There is no fully local/official path for Hive or Ring.** Hive is necessarily cloud polling; Ring is either reverse-engineered cloud/mobile-protocol access or official backend-mediated partner access.
2. **Video and persistent events are the real bridge justification.** The bridge should not become a mandatory server for Tapo/Hive; it exists because iOS 15/A8 plus Ring push/WebRTC make a small always-on helper genuinely useful.

The next document, `docs/architecture.md`, can now be written with these constraints as fixed inputs rather than aspirations.
