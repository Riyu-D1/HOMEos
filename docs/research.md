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
| Ring | Reverse-engineered native client for account/device/history/media metadata and capability-gated controls | **Medium** for REST/auth/media metadata; **conditional/unproven** for foreground push and live WebRTC with a native dependency; **impossible** for dependable background realtime | **No server/bridge is permitted**; realtime push and live view are unavailable in the supported baseline pending physical validation | Unofficial APIs can break; FCM/WebRTC are substantial on iOS 15; recordings and official media access depend on subscription/encryption; official path requires a server backend and is mostly read-only for device configuration. |
| Home Assistant | Behavioural reference only; no runtime adapter or user-run server | N/A | **No** | Treating HA as a runtime dependency would violate the product constraint. |
| AI assistant | Provider-independent HTTPS tool-calling layer (OpenAI-compatible and Anthropic-shaped providers) | **High** as a cloud client | **No HOMEos bridge** | Requires internet and user-supplied provider key; no useful on-device LLM on A8/2 GB; safety confirmations must be deterministic rather than delegated to the model. |

The most important architectural consequence is unchanged: **Tapo and Hive can and should work fully inside the app. Ring remains the riskiest ecosystem because dependable background realtime requires vendor cooperation/APNs support that does not exist; the later spike nevertheless shows that foreground alerts and endpoint-native live view are conditional possibilities rather than categorical impossibilities.**

> Current-constraint correction (2026-12-11): the user now explicitly forbids a server or bridge of any kind. Later references in this document to an optional bridge, Node service, FFmpeg/go2rtc or official backend are retained only as technical evidence about what those features would require. They are not implementation permission and must not be built under the current constraints.


## Home Assistant core as the primary implementation reference

Per the project direction, the primary behavioural reference for the three difficult ecosystems is now **Home Assistant core itself**, not just the upstream protocol libraries. The inspected tree is [`home-assistant/core`](https://github.com/home-assistant/core) at commit `0d4b17d2527c431d554a4afa99515e45317500d4` (10 December 2026). HOMEos must **not** run or embed Home Assistant; the Swift adapters should port the integration behaviour.

Exact dependency pins read from the integration manifests:

| HA integration | Manifest classification | Exact library requirement | Upstream licence | HOMEos use |
|---|---|---|---|---|
| `homeassistant/components/tplink` | `local_polling`, platinum quality | `python-kasa[speedups]==0.13.0` | GPL-3.0 | Behavioural source of truth for discovery, transport selection, polling, error handling and feature mapping. Reference only; clean-room Swift implementation. |
| `homeassistant/components/hive` | `cloud_polling` | `pyhive-integration==1.0.10` | MIT | Behavioural source of truth for Beekeeper endpoints, Cognito SRP/device auth, token refresh, polling throttling and state mappings. |
| `homeassistant/components/ring` | `cloud_polling`, bronze quality | `ring-doorbell==0.11.0` | LGPL-3.0-or-later | Behavioural source of truth for OAuth/session refresh, polling/event indexing, capability mapping and WebRTC signalling. MIT `ring-client-api` remains useful evidence for reverse-engineered wire behaviour, not a runtime dependency. |

Cross-integration implementation lessons that apply everywhere:

- authentication failure is a distinct user-actionable state, not a generic offline error;
- command execution is followed by a coordinated refresh because cloud/device state propagation is not instantaneous;
- transport errors, authentication errors and malformed/unexpected device state are surfaced differently;
- capabilities are derived from device-reported modules/features/capability lists rather than product names;
- polling is centralised per device/account and writes do not blindly spawn unlimited concurrent device requests;
- entity availability is explicitly based on both transport success and device-reported online state.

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
- python-kasa uses that metadata to select XOR, AES/`securePassthrough` or KLAP rather than guessing from model number; unsupported/newer encryption types are rejected explicitly instead of being misidentified.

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
- Fixture failure-injection exposed one implementation-specific recovery rule: because the client increments the KLAP sequence before the encrypted request can reach the device, a transport failure desynchronises the session even when the device never saw the request. Transport failures must reset the KLAP session before retrying/returning the failure, or recovery is blocked by later signature mismatches.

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


## 1.4 Home Assistant TP-Link behaviour to port

The exact HA integration behaviour is more specific than the earlier library-only notes:

- Discovery runs at startup and then every **15 minutes** across IPv4 broadcast addresses, with 5-second discovery/connect timeouts.
- Normal device polling is every **5 seconds**. Battery-powered cameras are polled every **10 minutes** because every poll can wake them. HS300 power-strip child energy coordinators use 60 seconds to avoid flooding the device.
- HA persists the discovered connection parameters (`device_family`, encryption type, login version, HTTPS flag and HTTP port) and reuses them on restart. Discovery updates them when they change.
- The stable identity is the device MAC. If the device found at a cached IP has a different MAC from the configured unique ID, HA does **not** control it; it waits for rediscovery because the DHCP lease may have moved.
- Shared TP-Link cloud credentials are tried first; credential hashes are persisted where possible. If a stored hash stops authenticating, HA removes it and starts reauthentication.
- `AuthenticationError` starts reauth. Other `KasaException`/timeout failures make the coordinator update fail without conflating them with bad credentials.
- Commands are followed by a refresh debounced by **0.35 seconds**, because devices need a short time to reflect state changes.
- `SmartProtocol` batches independent reads through `multipleRequest` in batches of five, retries connection/retryable/timeout failures with a one-second backoff, disables batching for devices that mishandle it, and falls back to individual methods for missing responses.
- Capability mapping is module/feature-driven. `component_nego` plus device-info keys decides whether brightness, colour, colour temperature, effects, energy, child devices and camera modules exist.
- Internal light brightness is 0–100. HA scales UI brightness 0–255 to/from percent. Brightness 0 is treated as off. Colour temperature is clamped to the device-reported range; hue is integer 0–360 and saturation 0–100. Setting HSV explicitly sends `color_temp: 0` because colour temperature otherwise takes precedence.
- Camera live-view credentials are separate Tapo camera-account credentials. Live view is opt-in; HA validates RTSP first through its HLS stream path and falls back to an ffmpeg snapshot for models that do not work with HLS.
- In pinned `python-kasa==0.13.0`, protocol selection is: legacy `IOT.XOR` → XOR, `IOT.KLAP` → KLAP v1 or v2 depending on login version, `SMART.AES` → AES/`securePassthrough`, `SMART.KLAP` → KLAP v2, and camera HTTPS AES → the smart-camera SSL AES transport. TPAP/SPAKE2+ is **not** part of this HA-supported matrix, so initial HOMEos behaviour should match HA: detect unsupported encryption clearly rather than pretending TPAP is implemented.

## 1.5 Tapo feature feasibility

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

## 1.6 Model/capability facts useful for fixtures

The inspected fixture corpus shows why capabilities must be negotiated rather than inferred only from product family:

- **L530** exposes colour, colour temperature, presets and light effects.
- **L510** is dimmable white only; its colour temperature range is effectively fixed at 2700 K.
- **L920** light strip exposes colour plus strip/segment effect components.
- **P100** exposes basic plug state and no energy monitoring component.
- **P110** exposes energy monitoring components such as `get_current_power`, `get_energy_usage` and protection features.
- Component lists use identifiers such as `brightness`, `color`, `color_temperature`, `light_effect`, `energy_monitoring`, `power_protection`, `preset`, `segment_effect` and `tpap`.

## 1.7 Tapo licensing and fixture policy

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
| `pyhive-integration` `2.0.0b5` wheel | [PyPI release](https://pypi.org/project/pyhive-integration/2.0b5/) | MIT metadata | Supplemental schedule-write evidence: exact seven-day/non-empty/unique-minute validation, heating `target` versus hot-water `status`, key dropping/sorting and post-write verification because Hive can echo success while ignoring the write. |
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

Normal node requests use the Cognito ID token directly in the `Authorization` header (no `Bearer` prefix) plus a Hive-like user agent; camera endpoints are the exception in pyhive and use Bearer-style headers. A single `/nodes/all` response carries the majority of home state, which is efficient for an iPad app.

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
- pinned pyhive replaces cached product/device dictionaries only when the fetch returns non-empty collections; empty initial product/device data is treated as requiring reauthentication;
- schedule writes are verified by re-reading state because Hive can return success/echo without storing the requested schedule.

HOMEos should follow the effective pinned behaviour with a conservative 120-second default unless user-triggered, and always distinguish fresh cloud state from cached state.


## 2.4 Home Assistant Hive behaviour to port

Pinned HA behaviour (`pyhive-integration==1.0.10`) is more nuanced than “poll every 15 seconds”:

- HA entity `SCAN_INTERVAL` is 15 seconds, but pyhive's own session gate defaults to **120 seconds** and HA does not pass an options override in the current setup path. The practical cloud fetch cadence is therefore normally no more often than two minutes; pyhive enforces a minimum of 15 seconds if configured lower.
- Every entity can call `updateData`, but pyhive single-flights the whole-home fetch with a lock and re-checks the timestamp after acquiring it. Slow or concurrent polls reuse per-entity cached state rather than issuing duplicate requests.
- After a failed network/API poll, pyhive schedules the next retry approximately **30 seconds later** by rewinding `lastUpdate`; a timeout marks the poll as slow and keeps cached state.
- A successful write is followed immediately by a full `getDevices` refresh in pyhive, then HA's `refresh_system` dispatcher updates entities. This is the correct command-feedback pattern for HOMEos.
- Beekeeper requests use a 5-second timeout, `content-type: application/json`, `Accept: */*`, the mobile-like user agent `Hive/12.04.0 iOS/18.3.1 Apple`, and the Cognito **ID token directly** in the `Authorization` header for normal node APIs.
- Tokens refresh at **90% of lifetime**, inside a lock with a double-check after acquiring it. Refresh uses `REFRESH_TOKEN_AUTH` and includes `DEVICE_KEY` when present. Refresh expiry/failure falls back to login attempts at 0, 5 and 10 seconds. SMS challenge, invalid credentials or exhausted retries become a user-actionable reauthentication state.
- If `/nodes/all` returns 401/403 even after token refresh, pyhive performs device re-login and retries the API call at 0, 5 and 10 seconds before requiring user reauth.
- HA lowercases the username before login because the Cognito pool treats email case sensitively.
- HA stores tokens/device metadata in its config entry and keeps the password there for reauthentication. HOMEos should **not** copy that storage choice literally: tokens, device keys and any retained password belong in Keychain, never in SQLite or plain files.
- Heating mapping: `SCHEDULE` → auto/schedule, `MANUAL` → heat/on, `OFF` → off. Action is heating when the device-reported heating boolean is true, idle when false. HA's quick boost preset is 30 minutes at current temperature rounded to the nearest 0.5 °C plus 0.5 °C. pyhive validates positive minutes and target within min/max, and boost-off restores `props.previous.mode` plus target for previous manual/off states.
- Temperature-unit handling is a live-validation risk. pyhive does not convert values itself: it labels heating values with the account `temperatureUnit` and HA interprets them in that unit. HOMEos therefore converts canonical Celsius only at the adapter boundary. The hard-coded 5–32 °C heating limits are physical Celsius limits and must not be converted as if they were Fahrenheit. Real Fahrenheit-account evidence is still needed because the pinned fixture account is Celsius and `nathermostat` is not exposed by pinned HA.
- Hot-water mapping: `SCHEDULE`, `MANUAL`/`ON`, `OFF`; boost uses `mode: "BOOST"` with minutes and boost-off restores `props.previous.mode`.
- Light mapping: warm-white brightness only; tuneable colour temperature; colour-tuneable either colour temperature or HS depending on device mode. HA brightness 0–255 converts to a percentage rounded to the nearest 5%, minimum 5% when nonzero. The Hive wire value for colour temperature is Kelvin; pyhive converts it to mireds for HA, and current HA converts that back to Kelvin (roughly 2700–6500 K), so HOMEos should keep canonical Kelvin rather than introducing mireds. Colour writes send `(hue, saturation, 100)` in HA because HA HS colour does not carry brightness; Hive does have a separate HSV `value` field.
- Hive has no realtime push path in HA; all state is cloud polling. HOMEos must expose staleness rather than pretending events are instantaneous.

## 2.5 Hive feature feasibility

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
| Heating/TRV schedules | Reverse-engineered | Medium/high | Implemented adapter-specific whole-week read/replace; real-device validation still required | Hive accepts whole-week replacement; slots use lowercase weekday keys, minute offsets and `target`/`status` values. HOMEos validates the complete week, sends nested JSON, refreshes and compares the stored week because upstream warns Hive can echo success while ignoring writes. Fahrenheit conversion is fixture-tested only and needs live evidence. |
| Hive plugs/lights/contact/motion sensors | Reverse-engineered | Medium/high | Implement in the first Hive adapter milestone | Fixture coverage is strong. Motion/contact are poll-derived state, not realtime events. |
| Sense smoke/CO/glass/bark detection | Reverse-engineered | Medium | Defer domain-model support | pyhive exposes these as separate binary sensors from `sense` product props. HomeCore does not yet have accurate safety-sensor capability types, so they must not be misrepresented as motion events. |
| Hub/siren alarm and hub diagnostics | Reverse-engineered | Medium | Defer | `siren` devices map to an HA alarm control panel upstream; security semantics need a deliberate model and confirmation design. Hub connectivity diagnostics are useful but not required for basic control. |
| Hive actions/automations | Reverse-engineered | Medium/low | Do not implement yet | pyhive contains action switch code, but the pinned discovery gate does not include `action` in `HIVE_TYPES["Switch"]`, so the pinned HA path does not actually create action entities. |
| Heat on Demand | Reverse-engineered | Medium | Defer/optional | Requires careful semantics. |
| Real-time push events | Not realistically available | Low | Do not design around it | Hive integration is cloud polling; no public push channel found. |
| Local control of heating | Not realistically available | Low | Do not implement | Hive hub protocol is not documented; cloud dependency remains. |

## 2.6 Hive fixture facts

The pinned pyhive 1.0.10 anonymised fixture (`src/data/data.json`) has:

- top-level `original` and `parsed` sections;
- parsed keys `user`, `products`, `devices` and `actions`;
- 19 products, 19 devices and 5 actions;
- product types including `activeplug`, `colourtuneablelight`, `contactsensor`, `heating`, `hivecamera`, `hotwater`, `motionsensor`, `nathermostat`, `sense`, `trvcontrol`, `tuneablelight` and `warmwhitelight`;
- device types including `hub`, `thermostatui`, `boilermodule`, `trv`, plugs, lights, sensors and camera.

The MIT licence makes this fixture much safer to use as a reference than the Tapo GPL corpus. If copied/adapted, include attribution and the MIT licence text.

## 2.7 Live negative-authentication evidence — 2026-12-11

A deliberately invalid `example.com` Hive login was attempted once through `homecore-cli` with sanitized HTTP capture enabled. Live behaviour matched the ported shape through the rejection boundary: the SSO page exposed the expected Cognito pool/client script values, password SRP began with `USER_SRP_AUTH`, Cognito returned `PASSWORD_VERIFIER`, and the verifier challenge was rejected with `400 NotAuthorizedException` / `Incorrect username or password.` HOMEos mapped that to `Hive password was rejected` and CLI exit 2. The capture contained no raw fake username, password, SRP secret or account identifier markers after sanitiser correction.

This validates live SSO scraping and the SRP wire path only up to wrong-password rejection. It does **not** validate a successful login, SMS 2FA, remembered-device registration, token refresh, Beekeeper acceptance or any real Hive device.

---

# 3. Ring

Ring requires the most nuanced decision because the credible technical paths have different product constraints. Under the current no-server/no-bridge requirement, only the reverse-engineered native cloud baseline is in scope.

## 3.1 Sources inspected

| Source | Commit/link inspected | Licence | How it was used |
|---|---|---|---|
| `ring-client-api` | [`dgreif/ring`](https://github.com/dgreif/ring), shallow clone at `356655a` | MIT | Unofficial auth/session/device/media/push/live-view implementation and fixtures. |
| `ring-mqtt` | [`tsightler/ring-mqtt`](https://github.com/tsightler/ring-mqtt), shallow clone at `59aab41` | MIT | Evidence about why realtime/live-video implementations converge on external streaming infrastructure; not an implementation template under the no-server constraint. |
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

WHEP is recommended by Ring for browser/mobile apps, but implementing a WebRTC/WHEP client natively on iOS 15 is still a significant dependency and runtime burden on A8. The simpler FFmpeg bridge path is technically credible but forbidden by the current product constraint.

### Official-path conclusion

The official private-app API is **credible and strategically important**, especially as a fallback if unofficial APIs break. However:

- it does not remove the need for a bridge/server;
- it may cost money through Ring Protect;
- it requires developer onboarding;
- real-time events need a public webhook endpoint or polling;
- it does not obviously provide broad device control.

Therefore it is **out of scope while the no-server/no-bridge constraint stands**. It can be reconsidered only if the user explicitly accepts backend infrastructure, onboarding and possible Ring Protect cost.

## 3.3 Reverse-engineered `ring-client-api` path

> **Feasibility update — 2026-12-15:** the dedicated evidence spike at `docs/research-notes/ring-webrtc.md` supersedes the categorical realtime/live-view feasibility language in this older section. Its conclusion is narrower than “impossible”: live view/two-way talk is conditionally feasible entirely on the iPad with a native WebRTC dependency, and Ring/FCM alerts are conditionally feasible only while HOMEos is foreground. Neither is validated on the physical iPad yet, so the conservative shipping baseline below remains correct until the spike's implementation gate is completed.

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

Implementing FCM push-receiver semantics natively in Swift was initially rejected as too complex and fragile for the first baseline. The later spike narrowed the answer: the wire/protobuf/Web Push pieces are implementable and no HOMEos relay is required, but the result can only be a foreground-only optional enhancement because iOS does not give HOMEos a dependable background wakeup and Ring does not send APNs to HOMEos. Polling therefore remains the guaranteed baseline.

### Live view

`ring-client-api` contains two live-view implementation layers:

1. newer/simple SDP exchange against `https://api.ring.com/integrations/v1/liveview/start` and `/end` using `protocol: webrtc`;
2. mature streaming connection using a signalling socket ticket from the Ring app API and a WebRTC implementation (`werift`).

The mature `StreamingSession` pipes RTP packets into FFmpeg through SDP/UDP loops because Node/Homebridge uses that media for recording and redistribution. Default video handling can copy the video codec rather than transcode it. The later spike established that this FFmpeg plumbing is a host-integration artifact, not a Ring protocol requirement: the underlying WebRTC peer has already terminated transport security and emits decrypted RTP. That makes a native WebRTC implementation plausible, but it does not prove A8 sustained decode/render/audio performance; live view therefore remains outside the supported baseline until physical validation.

`ring-mqtt` independently validates that production-quality redistribution often uses external infrastructure: it combines `ring-client-api` with `go2rtc`, exposes live streams/event playback through RTSP, and has substantial real-world streaming reliability work. That is evidence for integration difficulty and reliability risk, not proof that the first WebRTC endpoint needs a bridge and not permission to add one.


## 3.4 Home Assistant Ring behaviour to port

Pinned HA behaviour (`ring-doorbell==0.11.0`) supplies the concrete implementation baseline:

- HA creates a stable random hardware UUID once and reuses it for reauth; reconfiguration deliberately creates a new authorised-device entry. Tokens are persisted and updated whenever the library refreshes them. Passwords are not stored after token acquisition.
- OAuth token endpoint is `https://oauth.ring.com/oauth/token`; the unofficial client identity is `ring_official_android`, scope `client`, using the password grant for first login and refresh-token grant thereafter. Initial login sends `User-Agent` and `hardware_id`; 2FA uses `2fa-support: true` and `2fa-code`. HTTP 412 means 2FA is required.
- Ring API requests carry `User-Agent` and `hardware_id`; access-token expiry triggers a locked refresh with protection against duplicate concurrent refreshes and one retry after a 401.
- Session creation posts hardware id, API version 11, device model and Android OS metadata to `/clients_api/session`. The first HA coordinator refresh performs full session/devices/dings/groups initialisation; subsequent one-minute coordinator refreshes primarily update devices. Health data and the latest 10 history items are fetched only for devices with subscribed entities.
- HA's Ring polling interval is **1 minute**. Realtime behaviour comes from the push listener, not polling.
- The push listener starts lazily only when event entities have listeners and stops when none remain. Startup timeout is 10 seconds. It registers an FCM token back to Ring with `pn_service: fcm`, checks receiver state every 60 seconds, refreshes the Ring session every 12 hours, retries failed maintenance after 300 seconds, and treats repeated notification keys as updates rather than new events. Ring events expire after 180 seconds in this implementation.
- Event capabilities are explicit: ding events require ding capability, motion events motion-detection capability, and intercom unlock events open capability.
- Ring camera support is split into live view and last-recording entities. Last recording exists only for doorbells with subscription. Snapshot capture first tries Ring's snapshot endpoint with a short wait; if that fails, HA may fall back to extracting a frame from the latest ready recording through ffmpeg. No-subscription is a distinct user-facing error.
- HA uses ffmpeg for recording frame extraction/MJPEG and delegates live view to WebRTC. The pinned library requests a signalling ticket from `https://prd-api-us.prd.rings.solutions/api/v1/clap/ticket/request/signalsocket`, connects to Ring's signalling websocket, sends a `live_view` SDP offer, forwards ICE candidates, activates the session and sends websocket pings every five seconds. This confirms the implementation is intricate, but the later spike shows the client position itself can be native; A8 performance and Ring interoperability still require hardware validation.
- Commands such as light/siren/settings writes are capability-gated. Ring light entities suppress incoming coordinator state for five seconds after a write because Ring cloud state lags behind the command.
- Intercom open is a sensitive write using a JSON-RPC-shaped `unlock_door` command; this belongs behind HOMEos confirmation gates.

## 3.5 Ring feature feasibility matrix

| Feature | Unofficial/native classification | Official API classification | Native Swift feasibility | HOMEos baseline decision |
|---|---|---|---:|---|
| Email/password auth with 2FA | Reverse-engineered | Official OAuth account linking, but backend-mediated | Medium | Implement native interactive auth for unofficial path; never store password after token acquisition. |
| Refresh token rotation | Reverse-engineered | Official OAuth refresh | High | Implement central token persistence/refresh; treat rotation as normal. |
| Device/location listing | Reverse-engineered | Official | High | Native REST decoding feasible. |
| Camera health/battery/connectivity | Reverse-engineered | Official status/capabilities | High | Expose conditionally per model. |
| Motion/ding events | Reverse-engineered FCM push | Official public webhooks | Conditional foreground-only; low/impossible as dependable background realtime | Native baseline polls event history and is delayed. A reverse-engineered foreground FCM socket may be validated later as an optional enhancement, but background/screen-off realtime remains unavailable because Ring does not send APNs to HOMEos. |
| Snapshots | Reverse-engineered endpoint | Official image snapshot flow, subscription gated | Medium/high | Native request/fetch for unofficial path; exact freshness/frequency needs real-device validation. |
| Recorded event list/history | Reverse-engineered | Official event history, subscription gated | High for metadata | Native metadata listing feasible; playback/download through authenticated URL when Ring permits it. |
| Recording playback/download | Reverse-engineered | Official MP4 media clips, subscription/encryption caveats | Medium | Native download/play of MP4 may work; no proxy/transcode path is permitted under the current constraint. |
| Live view | Reverse-engineered WebRTC | Official WHEP/RTSPS, backend/subscription gated | Conditional with a native WebRTC dependency; unproven on A8 | Not in the supported baseline. Do not pretend support. The no-server constraint does not itself forbid the endpoint-native design, but implementation must remain hidden/experimental until physical Ring/iPad validation succeeds. |
| Camera light/siren controls | Reverse-engineered | Mostly absent/limited in official partner surface | Medium | Implement capability-gated native control; siren remains a sensitive command. |
| Motion/settings writes | Reverse-engineered | Mostly read-only official configurations | Medium | Defer; not core brief requirement. |
| End-to-end encrypted video | Not realistically available | Officially acknowledged unreadable | Low | Detect/report unsupported rather than failing mysteriously. |

## 3.6 Recommended Ring baseline architecture

The research-backed baseline is:

- **Native Ring adapter** in HomeCore:
  - interactive username/password/2FA login;
  - refresh-token persistence/rotation;
  - location/device discovery;
  - camera state/health/battery;
  - snapshot/recording metadata where feasible;
  - camera light/siren commands behind capability and sensitivity gates;
  - one-minute polling of device data and recent event history;
  - explicit degraded mode for realtime push and live view.
- **No server or bridge implementation** under the user's current hard constraint. Missed-event collection while the iPad is suspended, dependable background realtime alerts and any official partner backend remain out of scope. Foreground FCM ingestion and endpoint-native WebRTC live view are no longer categorically impossible, but they are experimental follow-up work rather than part of the supported baseline until validated.
- **Possible future official mode only if constraints change**: the official private-app flow still requires backend infrastructure, developer onboarding/allowlisting, public webhooks for push-style events and possibly a paid Ring Protect plan/trial.

This satisfies the user's hard requirement by making Ring honest but conservative: devices, snapshots/history metadata and supported controls are native; realtime push and live video are not advertised as supported. If the later physical validation succeeds, foreground alerts and live/talk can be reconsidered without adding a HOMEos server, while background realtime remains impossible.


## 3.7 Native implementation result — 2026-12-11

The first native Ring baseline now exists in `Sources/HomeCore/Ring/` and is fixture/scripted-cloud tested. It implements the evidence above as follows:

- password/refresh OAuth grants with `ring_official_android`, `client` scope, form-encoded pinned-`ring-doorbell` request bodies, HTTP Basic client authentication, the Android user agent used by `ring-client-api`, hardware id, `2fa-support` and `2fa-code` handling for HTTP 412;
- raw refresh-token login plus decoding of `ring-client-api`'s base64 wrapped token shape (`rt`/`hid`); push credentials in `pnc` are intentionally unused because FCM push is out of scope;
- access-token refresh before expiry, refresh-token rotation persistence, one retry after an unauthorized API response, and session recreation after token refresh or after 12 hours;
- `/clients_api/session`, `/clients_api/ring_devices`, pinned `/clients_api/doorbots/{id}/history` event history with lossless 64-bit ding-ID parsing, freshness-bounded snapshot requests, recording-URL, floodlight and siren endpoints (including the JSON `null` PUT body required by current Ring servers);
- camera/doorbell mapping into HomeCore capabilities for camera metadata, connectivity, battery, motion/ding event history, camera light and siren;
- upstream-style post-write suppression so recently commanded camera-light/siren state is not overwritten by lagging cloud reads during the verification delay window;
- one-minute polling for devices and recent event history. Existing history is treated as a baseline so old events are not replayed as new after startup;
- HomeController routing/validation, including sensitive siren commands.

Important limits verified by design rather than live devices:

- no valid live Ring account or camera has been contacted;
- realtime motion/ding push is not implemented in the baseline because the reference implementation depends on reverse-engineered Android FCM push-receiver semantics; the later spike proves compile-level feasibility only for a foreground enhancement;
- live view/WebRTC is not implemented in the baseline; the later spike makes endpoint-native playback plausible but leaves A8 performance, Ring interoperability, packaging and legal validation unresolved;
- event freshness is therefore normally up to the one-minute poll interval plus Ring cloud/history latency;
- exact subscription, Ring Edge/end-to-end-encryption and per-model light/siren behaviour still need real-account validation if the user later chooses to provide a test account interactively.

Live negative-login evidence on 2026-12-11 is inconclusive rather than a wire-shape proof: a deliberately invalid `example.com` login through HOMEos received HTTP 406 `text/plain` from Cloudflare at `oauth.ring.com`. Direct curl probes and the pinned `ring-doorbell==0.11.0` Python client from the same VM also received 406, so the current evidence points away from a HOMEos-only wire-shape defect but still does not isolate account rejection from cloud-edge/TLS blocking. This must be retested from the user's network and then with a valid interactively supplied account before changing the pinned wire format.


---

# 4. Home Assistant reference boundary

Home Assistant core is the primary behavioural reference because its integrations are maintained, evidence-rich implementations of Tapo, Hive and Ring behaviour. It is not a HOMEos runtime component.

Research into the official Home Assistant REST/WebSocket APIs remains useful only as evidence about entity/state/service semantics. Under the user's hard constraint there is no optional Home Assistant adapter, no requirement that the user run HA, and no HOMEos server/bridge that proxies HA. The direct Tapo, Hive and Ring adapters must stand on their own.

This also means Home Assistant's realtime WebSocket architecture is not a valid product workaround for iPad suspension or Ring push/video gaps. Foreground resume refresh, persisted state and honest degraded capabilities are the in-scope answers.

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
- Ring events missed while suspended cannot be captured continuously under the no-server/no-bridge constraint;
- when the app returns to foreground it can refresh cloud/device history and persist what is still available, while honestly showing that realtime/missed-event coverage is not guaranteed.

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
- no server-side transcoding path is available; if native playback is impractical, the feature is unavailable rather than hidden behind infrastructure;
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
| Server/bridge RTSP/WebRTC → HLS | Yes technically | Rejected by product constraint | Technically proven, but forbidden because all connection logic must run in Swift inside the app. |

**Decision for architecture:** HomeCore currently exposes stream metadata/capabilities, not a custom video decoder. Ring live view is unavailable in the supported baseline, although the dedicated WebRTC spike may justify a later hidden experimental integration. Tapo camera RTSP is a later frontend/playback decision (for example a native player library such as MobileVLCKit if acceptable), not a backend bridge feature.

## 6.5 Swift/concurrency/platform APIs

- Swift async/await, `AsyncStream` and Combine are available on iOS 15.
- Observation framework is iOS 17+ and must not be used.
- `URLSessionWebSocketTask` is available on iOS 15 if a future first-party cloud protocol requires WebSockets; there are no Home Assistant/bridge WebSockets in the product architecture.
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

Implementation status on 2026-12-11: `scripts/build-unsigned-ipa.sh` follows this model with `codesign --sign -` rather than a completely signatureless binary, embeds `TROLLTROLL.com.riyud1.homeos` keychain access plus multicast networking, and validates the resulting ad-hoc signature locally. `scripts/test-ios-simulator.sh` uses a separate simulator-only entitlement embedded in the executable's `__TEXT,__entitlements` section because ad-hoc simulator signatures claiming application/keychain entitlements were rejected by the simulator runtime in local experiments. That simulator path proves the Security/Keychain calls work when the entitlement is visible, but it does not prove TrollStore installation or iPadOS 15 runtime behaviour.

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
| GRDB.swift | SQLite persistence | Yes; current docs state iOS 13+ | MIT | Use, pinned exactly. Version 7.x supports iOS 13+ but requires Swift 6.1/Xcode 16.3+, which the local Xcode 26 toolchain satisfies. |
| attaswift/BigInt | Hive Cognito SRP modular arithmetic | Yes; iOS 12+ per package metadata | MIT | Use, pinned exactly (v6.0.1 or a verified compatible release). Provides modular exponentiation needed for SRP. |
| CryptoKit/CommonCrypto/Security | Hashes, AES, RSA, randomness, Keychain | Yes | system | Use system APIs behind protocols. Validate MD5/AES-CBC/RSA details on both macOS and iOS builds. |
| stasel/WebRTC | Native WebRTC | claims iOS 15+ | BSD-like | Do not use in the current backend; heavy dependency and poor fit for A8. Revisit only if direct WHEP becomes necessary and real-device evidence justifies it. |
| MobileVLCKit | RTSP playback | broad legacy support | LGPL/VLC ecosystem | Frontend choice later, not a HomeCore dependency. Binary size/linking burden is significant. |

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
| Ring unofficial API breakage/token invalidation | High | Medium/high | Isolated adapter, persist rotating tokens, clear reauth path, honest adapter health. |
| Ring FCM/WebRTC complexity prevents a dependable supported feature | High | Medium | Do not implement realtime push/live view in the current product; document the limitation. The spike's foreground/endpoint-native path may be revisited behind an experiment flag after physical validation, while dependable background realtime remains impossible. |
| Ring subscription or E2EE prevents recordings/video | Medium | User-dependent | Detect capabilities/errors; document requirement; do not fake support. |
| Ring official private-app onboarding is too burdensome/server-dependent | Medium | Medium | Exclude it under the current no-server constraint; baseline uses the unofficial native path. |
| iPad suspension misses events | Medium | Certain | Accept/document the gap; use foreground resume refresh and persisted cloud history where the ecosystem retains it. |
| A8 memory pressure during video | High | Medium | H.264 only, one active stream, snapshot-first UI contract, low resolution/bitrate. |
| Keychain fails in TrollStore build | High | Unknown | ldid entitlements, physical-device smoke test, fallback encrypted-at-rest design only if absolutely necessary. |
| Local network permission denied | High | User-dependent | Clear error state/instructions; retry logic; manual cloud integrations still work. |
| iOS 15 runtime issue not caught by modern simulator | Medium | Medium | Deployment-target compile checks plus physical iPad validation before calling done. |
| AI prompt injection through device names/state text | Medium | Medium | Treat tool output as data, constrain schemas, deterministic confirmation gates, redact credentials/secrets. |
| Old Mac build thermals | Low/medium | Medium | Avoid redundant parallel builds, use targeted tests, CI for heavier validation. |

---

# 9. Research-backed decisions going into architecture

These are not final implementation details, but they should constrain `docs/architecture.md`:

1. **Adapter isolation is mandatory.** Tapo, Hive and Ring must fail independently. No shared mutable auth/session state.
2. **Capabilities are evidence-driven.** Use component negotiation, fixture data and real model metadata; do not infer energy monitoring, colour or effects from product family alone.
3. **Tapo is direct/local.** Follow HA/python-kasa 0.13.0: discovery + manual IP, KLAP v1/v2 and AES `securePassthrough`; TPAP-only devices are detected and reported unsupported in milestone 1.
4. **Hive is direct/cloud.** Implement HA/pyhive 1.0.10 Cognito SRP, remembered-device login and token lifecycle natively. Use pyhive's effective conservative polling/retry behaviour and expose cloud staleness.
5. **Ring is native and honestly degraded.** Follow HA/ring-doorbell 0.11.0 for native auth/session/device/history/media metadata. Realtime push, guaranteed missed-event capture and live view are unavailable in the supported baseline; foreground push/live view are experimental possibilities after the spike, but dependable background realtime remains impossible and the official private-app backend mode is also out of scope.
6. **Home Assistant is reference-only.** Do not implement a runtime HA adapter or require the user to run HA.
7. **No bridge exists.** There is no Node service, LAN helper, server API, FFmpeg/go2rtc component or hidden always-on process in the HOMEos architecture.
8. **The app is foreground-centred.** Persistence and refresh-on-resume are first-class. No promise of background execution on iPad.
9. **Video is capability metadata plus honest availability.** HomeCore does not currently decode video. Ring live view is unavailable until the endpoint-native WebRTC spike is validated on hardware; any future Tapo camera playback decision must be native to the app/frontend.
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
| `home-assistant/core` | `0d4b17d` (full `0d4b17d2527c431d554a4afa99515e45317500d4`) | Apache-2.0 |
| `python-kasa` main reference | `2f14d26` | GPL-3.0 |
| `python-kasa` pinned release | `0.13.0`, commit `0580eacc3e9433c69cbf733427ddb14140b46b41` | GPL-3.0 |
| `plugp100` | `ff6732a` | GPL-3.0 |
| `tapo-rs` | `d97dc99` | MIT |
| `pyhive` / `pyhive-integration` main reference | `2cba27f` | MIT |
| `pyhive-integration` pinned release | `1.0.10`, commit `f2412f28293e1abb6d93053f41d04ac72f6cbacf` | MIT |
| `pyhive-integration` supplemental wheel release | `2.0.0b5` | MIT metadata |
| `dgreif/ring` | `356655a` | MIT |
| `python-ring-doorbell` pinned release | `0.11.0`, commit `e71ae39f77bff9a9b969eff398eaa2900ac0b179` | LGPL-3.0-or-later |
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
2. **Video and persistent Ring events cannot be solved by a bridge in this product.** The user forbids external infrastructure, so those features are explicit gaps rather than hidden server dependencies.

`docs/architecture.md` implements these constraints as fixed inputs rather than aspirations.
