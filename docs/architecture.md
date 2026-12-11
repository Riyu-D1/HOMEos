# HOMEos architecture

**Date:** 2026-12-10  
**Branch:** `architecture/core` when committed  
**Target:** iPad mini 4 (A8, 2 GB RAM), iPadOS 15.8 maximum, deployment target iOS/iPadOS 15.0  
**Primary behavioural references:** Home Assistant core commit `0d4b17d2527c431d554a4afa99515e45317500d4` and the exact integration dependency pins documented in `docs/research.md`

This document is the implementation contract for the backend/core. It deliberately excludes the SwiftUI frontend. The frontend will consume the `HomeCore` facade and the contract in `docs/frontend-contract.md`.

---

## 1. Fixed inputs and design principles

### Fixed inputs

1. iOS/iPadOS 15.0 deployment target; no Observation framework, no modern-only SwiftUI APIs inside HomeCore.
2. Native Swift only in the app core. No web views or browser-based logic.
3. The iPad cannot be assumed to run in the background. Event persistence, foreground resume refresh and an optional always-on LAN bridge are first-class.
4. Tapo and Hive must work with the bridge switched off. Ring degrades without the bridge.
5. Home Assistant core is the behavioural source of truth for Tapo, Hive and Ring:
   - TP-Link: `python-kasa[speedups]==0.13.0` behind HA's `tplink` integration;
   - Hive: `pyhive-integration==1.0.10` behind HA's `hive` integration;
   - Ring: `ring-doorbell==0.11.0` behind HA's `ring` integration.
6. HOMEos does not run or embed Home Assistant. A separate optional adapter talks to a user-run HA server only when configured.
7. Reverse-engineered ecosystems can change. Adapter isolation and honest health states are required.
8. Credentials are secrets. They are never stored in SQLite, never logged and never included in AI prompts.

### Principles

- **Capability-first:** every device exposes only capabilities evidenced by discovery metadata, component negotiation or fixture-verified payload shape. Product-family guesses are not enough.
- **Small core:** one Swift package library target with clear internal folders, rather than many speculative SPM modules. Internal types are not public unless the frontend/CLI needs them.
- **Protocol boundaries at OS seams:** HTTP, UDP, keychain, clocks and persistence are injectable in tests. Integration abstractions exist because they are real requirements, not because “everything should be abstract”.
- **Foreground-centred:** no promise of background execution on the iPad. Polling loops can be suspended/restarted by the app lifecycle.
- **Immediate-write, verified-read:** after a successful command, perform the HA-style refresh appropriate to the ecosystem instead of trusting local state forever.
- **Fixture honesty:** fixture tests prove encoding/decoding and state mapping only. They do not prove live-device compatibility.
- **License hygiene:** GPL/LGPL code is behavioural reference only. HOMEos implements clean-room Swift logic. MIT fixtures may be adapted with attribution.

---

## 2. System context

```mermaid
flowchart LR
    subgraph iPad["iPad mini 4 · iPadOS 15"]
        UI["SwiftUI frontend\n(built later)"]
        HC["HomeCore Swift package\nfacade + adapters + persistence + AI"]
        KC["Keychain\n(credentials/tokens)"]
        DB[("SQLite\nGRDB cache/history/settings")]
        UI <-->|HomeController API, AsyncStream| HC
        HC <-->|secrets only| KC
        HC <-->|non-secret state/history| DB
    end

    subgraph LAN["Home LAN"]
        TAPO["TP-Link Tapo devices\nKLAP/AES/XOR over LAN"]
        BRIDGE["Optional HOMEos bridge\nNode/TypeScript\nLAN token auth"]
    end

    subgraph Internet["Internet services"]
        HIVE["Hive Beekeeper cloud\nreverse-engineered"]
        RING["Ring cloud\nreverse-engineered baseline"]
        HAAPI["User-run Home Assistant\nREST/WebSocket"]
        LLM["AI provider\nOpenAI-compatible or Anthropic"]
    end

    HC <-->|direct local control| TAPO
    HC <-->|direct cloud polling/control| HIVE
    HC <-->|native Ring auth/devices/media metadata| RING
    HC <-->|optional events/live-view helper| BRIDGE
    BRIDGE <-->|push/live video/media work| RING
    HC <-->|optional user server| HAAPI
    HC <-->|redacted capability/state tools| LLM
```

The bridge is not a general home-automation server. It is a small Ring helper that can keep running while the iPad is suspended and can use mature Node/ffmpeg libraries for push and video.

---

## 3. Package and module layout

A single Swift package at the repository root:

```text
Package.swift
Sources/
  HomeCore/
    Domain/              # homes, rooms, devices, capabilities, commands, events
    Adapters/            # adapter protocol, registry, manager, health
    Tapo/                # local TP-Link implementation
    Hive/                # cloud Hive implementation
    Ring/                # native Ring implementation + bridge client adapter
    HomeAssistant/       # optional HA REST/WebSocket adapter
    Persistence/         # GRDB schema, repositories, migrations
    Credentials/         # credential model + protocols + keychain implementation
    Events/              # event bus, activity log projection
    Networking/          # HTTP/UDP abstractions, retry, timeout
    AI/                  # provider protocol, tools, confirmation pipeline
    HomeController.swift # public facade
  homecore-cli/
    Commands/            # test/debug commands for real-device validation
Tests/
  HomeCoreTests/
    Fixtures/
      tapo/              # clearly labelled synthetic protocol fixtures
      hive/              # adapted MIT pyhive fixture data + attribution
      ring/              # adapted MIT ring-client-api fixture data + attribution
bridge/                  # optional Node/TypeScript Ring helper
scripts/                 # IPA/CI/helper scripts
docs/
```

### Exact Swift dependencies

Pinned in `Package.swift`; no floating versions:

| Package | Exact initial pin | Why |
|---|---|---|
| `https://github.com/groue/GRDB.swift.git` | `7.12.1` | SQLite persistence. Supports iOS 13+ but requires Swift 6.1/Xcode 16.3+, which the Xcode 26 toolchain satisfies. |
| `https://github.com/attaswift/BigInt.git` | `v6.0.1` | Arbitrary precision modular arithmetic required by Hive Cognito SRP. MIT. Supports iOS 12+. |

CryptoKit, CommonCrypto, Security, FoundationNetworking/URLSession and Network.framework are system dependencies. Any use of an Apple-only API is behind a protocol and compiled conditionally so macOS tests can use in-memory/fake implementations.

### Why one library target

Multiple internal SPM targets would not improve correctness here and would slow compilation on the user's older Intel Mac. A single `HomeCore` target keeps imports simple. Folder boundaries and `internal`/`public` access control enforce separation. If the package becomes large after real-device validation, it can be split then with evidence.

---

## 4. Domain model

### 4.1 Identity and hierarchy

```mermaid
classDiagram
    class Home {
      +UUID id
      +String name
      +Date createdAt
      +Date updatedAt
    }
    class Room {
      +UUID id
      +UUID homeID
      +String name
      +Int sortOrder
    }
    class Device {
      +DeviceID id
      +IntegrationID integrationID
      +String nativeID
      +UUID? roomID
      +String name
      +String? manufacturer
      +String? model
      +String? firmwareVersion
      +String? hardwareVersion
      +CapabilitySet capabilities
      +DeviceState state
      +DeviceConnectivity connectivity
    }
    Home "1" --> "*" Room
    Room "0..1" --> "*" Device
```

`DeviceID` is a stable value type composed of integration ID and native device ID. It must remain stable across IP changes. For Tapo, use device ID/MAC from discovery/device info. For Hive, use product/device IDs. For Ring, use Ring's stable device API ID. Home Assistant entity IDs are namespaced by integration instance.

### 4.2 Capability model

Capabilities are data, not marker booleans scattered through types. They carry valid ranges/modes so validation and AI tools are precise.

```mermaid
classDiagram
    class Capability {
      <<enum>>
      power
      brightness
      colorHSV
      colorTemperature
      lightEffect
      thermostat
      heatingBoost
      hotWater
      camera
      motionSensor
      motionEvents
      dingEvents
      battery
      connectivity
      energyMetering
      contactSensor
    }
    class DeviceState {
      +Date updatedAt
      +Bool isReachable
      +Bool isStale
      +StateValueMap values
      +String? source
    }
    class DeviceCommand {
      +CapabilityKind capability
      +CommandParameters parameters
      +CommandSensitivity sensitivity
    }
    Capability --> DeviceCommand : validates
```

Planned cases and payload constraints:

| Capability | Data carried | Examples of validation |
|---|---|---|
| `power` | mutable/read-only | device reports `device_on` or equivalent |
| `brightness` | percent range, normally 1–100 | integer percent; 0 means off only when the integration semantics say so |
| `colorHSV` | hue 0–360, saturation 0–100 | Tapo HSV writes must clear `color_temp` |
| `colorTemperature` | min/max Kelvin | clamp/reject based on device-reported range |
| `lightEffect` | effect identifiers from fixture/device data | no invented static effect list unless observed |
| `thermostat` | min/max °C, supported modes, current/target keys | half-degree validation where Hive evidence requires it |
| `heatingBoost` | optional max duration plus min/max target | positive minutes, target in range; no invented Hive duration ceiling |
| `hotWater` | supported modes/boost | mode-specific payload shape |
| `camera` | snapshot/live-stream/recording support flags and stream kinds | RTSP/HLS URL exposed as metadata; no decoding in HomeCore |
| `motionSensor` | read-only occupancy/motion state | poll-derived state is not represented as realtime |
| `motionEvents`/`dingEvents` | event retention/expiry semantics | no fake realtime guarantee |
| `battery` | percent/state keys | read-only |
| `connectivity` | online/RSSI/last-seen keys | read-only |
| `contactSensor` | open/closed state | read-only |
| `energyMetering` | measurement keys | only if device/component evidence exists |

`DeviceState` uses typed state keys for common values (`power`, `brightnessPercent`, `hueDegrees`, `temperatureCelsius`, `targetTemperatureCelsius`, `thermostatMode`, `batteryPercent`, `online`) plus integration-specific namespaced keys when necessary. This prevents fake normalization of semantics while still giving the UI predictable keys.

### 4.3 Commands

Commands are explicit typed values. The adapter validates them against the capability and current device family before touching the network.

```swift
// Shape only; exact access levels/types are implementation details.
public enum DeviceCommand: Codable, Sendable {
    case setPower(Bool)
    case setBrightness(percent: Int)
    case setColorHSV(hue: Int, saturation: Int, brightness: Int?)
    case setColorTemperature(kelvin: Int, brightness: Int?)
    case setThermostatSetpoint(celsius: Double)
    case setThermostatMode(ThermostatMode)
    case startHeatingBoost(minutes: Int, targetCelsius: Double)
    case stopHeatingBoost
    case setHotWaterMode(HotWaterMode)
    case startHotWaterBoost(minutes: Int)
    case stopHotWaterBoost
}
```

Every command returns `CommandResult` with:

- accepted/rejected outcome;
- device ID and command echo;
- whether a refresh was scheduled/performed;
- integration-specific diagnostic code, if any;
- no credential or raw secret material.

Sensitive commands are not blocked at this layer; they are marked sensitive and intercepted deterministically in the AI/UI workflow before adapter execution. Examples: thermostat/hot-water changes, intercom unlock, siren/light security controls, bulk actions and destructive settings.

---

## 5. Adapter architecture

```mermaid
flowchart TB
    UI[Frontend / CLI] --> HC[HomeController]
    HC --> REG[AdapterRegistry]
    REG --> TAPO[TapoAdapter\nactor-isolated]
    REG --> HIVE[HiveAdapter\nactor-isolated]
    REG --> RING[RingAdapter\nnative + optional bridge]
    REG --> HA[HomeAssistantAdapter\noptional]
    TAPO --> BUS[HomeEventBus]
    HIVE --> BUS
    RING --> BUS
    HA --> BUS
    HC --> STORE[(Persistence)]
    HC --> CREDS[CredentialStore]
```

### Adapter protocol

```swift
public protocol IntegrationAdapter: Sendable {
    var integrationID: IntegrationID { get }
    var kind: IntegrationKind { get }
    var health: AdapterHealth { get }

    func start() async throws
    func stop() async
    func discoverDevices() async throws -> [Device]
    func refreshAll() async throws
    func refresh(deviceID: DeviceID) async throws
    func execute(_ command: DeviceCommand, on deviceID: DeviceID) async throws -> CommandResult
    func eventStream() -> AsyncStream<AdapterEvent>
    func healthStream() -> AsyncStream<AdapterHealth>
}
```

Authentication is intentionally separate because each ecosystem has a different interactive flow:

```swift
public protocol InteractiveAuthenticatingAdapter: IntegrationAdapter {
    func beginAuthentication(_ input: AuthenticationInput) async throws -> AuthenticationContinuation
    func continueAuthentication(_ input: AuthenticationInput) async throws -> AuthenticationContinuation
    func cancelAuthentication() async
}
```

`AuthenticationContinuation` is either authenticated, requires password/2FA/SMS input, requires bridge configuration, or failed with a user-actionable error. It never includes raw access tokens in public UI-facing models.

### Adapter manager isolation

`AdapterManager` owns adapter instances and their polling/event tasks. A failure in one adapter:

- sets only that adapter's health;
- logs a diagnostic event;
- does not cancel unrelated adapters;
- does not poison global device state; existing cached state is marked stale when appropriate.

Polling is centralised per adapter/account. Adapters must avoid unbounded parallel requests to the same device/cloud account.

### Health model

`AdapterHealth` distinguishes:

- `notConfigured`
- `authenticating`
- `needsAuthentication(userActionableMessage)`
- `ready`
- `degraded(reason, affectedCapabilities)`
- `offline(lastError, retryAt)`
- `unsupported(reason)`

This is critical for honest UX. For example, Ring can be `degraded` with native devices working but live events/video unavailable because the bridge is off.

---

## 6. Tapo adapter design

### Behavioural baseline

Follow HA `tplink` plus `python-kasa==0.13.0`:

- discovery/connect timeout: 5 seconds;
- normal polling: 5 seconds while the app is active;
- rediscovery: every 15 minutes while active;
- command refresh debounce: approximately 0.35 seconds;
- batching: up to five independent methods in `multipleRequest` where supported;
- retry transient connection/retryable/timeout failures, then mark device/coordinator unavailable;
- authentication failure is distinct and requires stored-credential review/reauth.

### Transport selection

Do not hard-code by model. Use discovery metadata:

```mermaid
flowchart TD
    D[Discovery response or saved config] --> M{mgt_encrypt_schm / encrypt_type}
    M -->|IOT.XOR| XOR[Legacy XOR transport\nUDP/TCP 9999]
    M -->|IOT.KLAP| KLAP[KlapTransport\nv1]
    M -->|IOT.KLAP + login_version >= 2| KLAP2[KlapTransportV2]
    M -->|SMART.AES| AES[AES securePassthrough]
    M -->|SMART.KLAP| KLAP2
    M -->|SMART.AES.HTTPS camera| SSLAES[Smart camera SSL AES\nphase 2/deferred]
    M -->|unknown/TPAP-only| UNSUP[Report unsupported clearly]
```

Initial implementation priority:

1. KLAP v1/v2 SMART bulbs/plugs;
2. AES `securePassthrough` SMART devices;
3. legacy XOR only if fixture/real-device evidence makes it necessary;
4. TPAP-only devices are detected/reported unsupported, matching the pinned HA support matrix;
5. smart-camera HTTPS/SSL AES transport is deferred until bulb/plug control is proven.

### KLAP implementation details to port

- v1 auth hash: `md5(md5(username) + md5(password))` byte-concatenation semantics as implemented upstream;
- v2 auth hash: `sha256(sha1(username) + sha1(password))`;
- v1 handshake digests use local seed+auth hash and remote seed+auth hash;
- v2 handshake digests use local+remote+auth hash and remote+local+auth hash;
- session key is the first 16 bytes of `sha256("lsk" + local_seed + remote_seed + user_hash)`;
- IV state derives from `sha256("iv" + seeds + user_hash)`: first 12 bytes prefix plus signed big-endian initial sequence;
- signature key is the first 28 bytes of `sha256("ldk" + seeds + user_hash)`;
- sequence increments before AES-CBC/PKCS7 encryption;
- request bytes are `sha256(signature_key + sequence + ciphertext) + ciphertext`;
- response is 32-byte signature + ciphertext and must be length/signature/sequence validated;
- HTTP 403 invalidates the session and triggers a fresh handshake;
- `TP_SESSIONID` cookie is part of session state.

### AES `securePassthrough` implementation details to port

- generate/export RSA-1024 key pair using Security;
- export the public key as X.509 SubjectPublicKeyInfo PEM by wrapping Apple's PKCS#1 export;
- handshake request includes fixed content length expected by devices;
- decrypt the returned key with RSA PKCS#1 v1.5;
- split decrypted bytes into AES-128 key/IV;
- AES-CBC/PKCS7 encrypt JSON, base64 it and wrap it in `securePassthrough`;
- login first sends user credentials, then the known default Tapo credentials only for the specific login error path observed upstream;
- session cookie timeout defaults to one day minus a 20-minute buffer;
- after token login, subsequent requests go to `/app?token=...`.

### Discovery and addressing

UDP discovery sends:

- XOR discovery request to broadcast port 9999;
- modern versioned RSA discovery query to ports 20002 and 20004;
- repeated packets over the 5-second window rather than one packet only.

Manual IP/hostname configuration is mandatory because iOS local-network privacy, multicast/broadcast entitlements and router isolation can all prevent discovery. If an IP responds with a different stable device identity than expected, HOMEos must not send commands to it; it waits for rediscovery.

### Capability and state mapping

Use `component_nego`, device-info keys and fixture evidence. For SMART bulbs:

- `device_on` → power;
- `brightness` component/key → brightness percent;
- `color` component plus hue/saturation keys → HSV;
- `color_temperature` component plus valid non-degenerate `color_temp_range` → colour temperature;
- light effects only if a device exposes the effect component/module;
- power strips/hub children through `get_child_device_list` and `control_child` only after parent control works.

Internal Tapo brightness stays 0–100. HA's 0–255 conversion is UI-side behaviour and should not contaminate HomeCore's canonical percent representation.

---

## 7. Hive adapter design

### Auth and credential lifecycle

```mermaid
sequenceDiagram
    participant U as User/CLI/Frontend
    participant A as HiveAdapter
    participant K as CredentialStore
    participant C as AWS Cognito
    participant B as Hive Beekeeper

    U->>A: username/password
    A->>C: Cognito SRP login
    C-->>A: SMS_MFA challenge or tokens
    opt SMS required
      U->>A: SMS code
      A->>C: respond to challenge
      C-->>A: tokens/new device credentials
    end
    A->>C: register/confirm remembered device
    C-->>A: device key + device verifier data
    A->>K: store tokens/device metadata securely
    A->>B: GET /nodes/all with ID token
    B-->>A: products/devices/actions/user
    A->>A: map capability-backed devices
```

Implement Cognito SRP using BigInt and system crypto:

- standard Cognito large group and generator 2;
- HKDF info `Caldera Derived Key`, output truncated to 16 bytes;
- Cognito-specific hex padding rules;
- random device password/salt/password verifier for device registration;
- `DEVICE_SRP_AUTH` and device-password-verifier challenge flow;
- remembered-device check via Cognito device attributes;
- explicit forget-device support using access token/device key.

Do not copy GPL/LGPL implementation text. pyhive is MIT and is the main behavioural reference, but the Swift implementation remains clean-room in structure.

### HTTP behaviour

Beekeeper baseline:

- base host `https://beekeeper.hivehome.com/1.0`;
- `GET /nodes/all` for whole-home data;
- writes through `/nodes/{productType}/{id}`;
- timeout 5 seconds;
- `content-type: application/json`, `Accept: */*`;
- mobile-like user agent evidence: `Hive/12.04.0 iOS/18.3.1 Apple`;
- normal node requests use the Cognito ID token directly in `Authorization`.

Token refresh:

- refresh at 90% of token lifetime;
- protect refresh with a single-flight lock;
- include `DEVICE_KEY` in `REFRESH_TOKEN_AUTH` when present;
- refresh expiry falls back to login attempts at 0/5/10 seconds;
- 401/403 after refresh triggers device re-login and retries at 0/5/10 seconds;
- exhausted or interactive-auth failures become `needsAuthentication`.

### Polling and writes

HA entities declare 15-second scans, but pyhive 1.0.10 defaults its internal session gate to 120 seconds and single-flights whole-home fetches. HOMEos follows the effective behaviour:

- default foreground poll interval: 120 seconds;
- user-initiated resume refresh allowed;
- failed poll schedules a retry around 30 seconds while preserving cached state;
- no duplicate concurrent whole-home fetch;
- successful writes trigger an immediate full refresh, as pyhive does;
- state exposes `updatedAt` and staleness because there is no realtime Hive push channel.

### Capability mapping

Initial scope:

| Hive type | HomeCore capability mapping |
|---|---|
| `heating`, `trvcontrol` | current temperature, target temperature, thermostat mode, heating action, boost if capability evidence exists |
| `hotwater` | mode and boost |
| `warmwhitelight` | power + brightness |
| `tuneablelight` | power + brightness + colour temperature |
| `colourtuneablelight` | power + brightness + either colour temperature or HS colour depending on mode |
| `activeplug` | power; energy only if fixture/device evidence exists |
| `contactsensor` | read-only contact state, battery/connectivity evidence |
| `motionsensor` | read-only motion state (`motionSensor`), battery/connectivity evidence |

Heating modes map exactly:

- `SCHEDULE` ↔ schedule/auto;
- `MANUAL` ↔ heat/manual/on;
- `OFF` ↔ off.

Hive boost behaviour must match pyhive: positive minutes, target within min/max, restore previous mode/target on boost off. HA's quick preset is 30 minutes at current temperature rounded to nearest 0.5 °C plus 0.5 °C.

Temperature-unit handling is isolated at the adapter boundary. HomeCore state and commands remain canonical Celsius; because HA/pyhive label raw heating values with the Hive account `temperatureUnit`, a Fahrenheit account is converted on read/write. The hard-coded 5–32 °C heating limits remain physical Celsius bounds. This needs real-account validation because the pinned fixture account is Celsius.

Explicitly out of the first Hive capability scope: `nathermostat` (present in the fixture but absent from pinned HA's supported product map), Sense smoke/CO/glass/bark detection, siren/alarm control, standalone hub diagnostics, Hive actions, Heat on Demand and schedule editing. These must be added deliberately with accurate capability types rather than pretending they are motion, power or thermostat features.

---

## 8. Ring adapter design

Ring is split honestly into a native adapter plus optional bridge capabilities.

```mermaid
flowchart TB
    subgraph Core[HomeCore]
      RN[RingNativeClient\nOAuth/session/devices/history]
      RB[RingBridgeClient\nLAN HTTP/WebSocket]
      RA[RingAdapter\nmerges native + bridge state]
      RN --> RA
      RB --> RA
    end
    RA --> BUS[EventBus]
    RB <-->|token-auth LAN API| BR[bridge service]
    RN <-->|HTTPS reverse-engineered| RC[Ring cloud]
    BR <-->|ring-client-api FCM/WebRTC/media| RC
```

### Native baseline

Follow HA/`ring-doorbell==0.11.0`:

- stable random hardware UUID, persisted once;
- OAuth token endpoint `https://oauth.ring.com/oauth/token`;
- initial password grant using `ring_official_android`, scope `client`;
- 2FA through `2fa-support` and `2fa-code`; HTTP 412 means code required;
- access-token refresh through refresh grant; refresh tokens rotate and are persisted atomically;
- Ring API requests carry `User-Agent` and `hardware_id`;
- session creation posts hardware id/API version/device metadata to `/clients_api/session`;
- initial refresh performs full session/devices/dings/groups initialisation;
- foreground polling interval: 1 minute, with health/history fetched only when needed;
- device capability mapping is explicit for doorbells, cameras, chimes, intercoms, motion/ding/open capabilities.

Never store the Ring password after token acquisition. Store refresh token/hardware ID in Keychain.

### Bridge-assisted capabilities

The native adapter exposes degraded capability state when no bridge is configured/reachable. The bridge adds:

- FCM motion/ding event ingestion;
- persisted missed-event buffer while iPad is suspended;
- snapshot refresh/proxying;
- recording download/proxying where subscription/encryption permits;
- WebRTC signalling/session management;
- HLS output suitable for AVPlayer, one active stream by default.

Bridge API contract is documented and versioned. Authentication uses a random shared bearer token stored in `.env` on the bridge and Keychain in the app. Bind to LAN by default; do not expose it publicly.

### Live video decision

HA delegates live view to WebRTC and uses ffmpeg for recording frame extraction/MJPEG. On an iPad mini 4, reimplementing Ring WebRTC + RTP + transcoding in Swift is a poor initial choice. HomeCore therefore treats live view as a **stream capability** whose concrete implementation is a local HLS URL supplied by the bridge. HomeCore does not decode video.

End-to-end encrypted Ring video is detected/reported unsupported rather than mis-decoded.

---

## 9. Optional Home Assistant adapter

This adapter is optional and does not affect the direct adapters.

```mermaid
sequenceDiagram
    participant HC as HomeAssistantAdapter
    participant HA as User-run HA server
    HC->>HA: GET /api/states (long-lived token)
    HA-->>HC: entity states
    HC->>HA: WS auth + subscribe_events state_changed
    HA-->>HC: state events while app foregrounded
    HC->>HA: POST /api/services/<domain>/<service>
    HA-->>HC: service result
```

Mapping is conservative:

- `light` → power/brightness/HSV/colour temperature only when attributes exist;
- `climate` → thermostat setpoint/mode/action when attributes exist;
- `switch` → power;
- `binary_sensor` motion/door/contact → read-only state/events;
- `camera` → stream/snapshot metadata only when concrete frontend-compatible URL can be derived;
- unknown domains remain unavailable rather than falsely normalized.

The adapter needs explicit HA URL and long-lived access token configuration. WebSocket reconnection uses capped exponential backoff and a foreground resume hook.

---

## 10. Credential architecture

```mermaid
flowchart LR
    A[Adapter] -->|CredentialRequest| P[CredentialStore protocol]
    P --> K[KeychainCredentialStore\nApple platforms]
    P --> M[InMemoryCredentialStore\ntests/CLI]
    A -.never stores secrets.-> DB[(SQLite)]
```

### Public boundary

```swift
public protocol CredentialStore: Sendable {
    func secret(for key: CredentialKey) async throws -> Data?
    func setSecret(_ data: Data?, for key: CredentialKey) async throws
}
```

Higher-level helpers encode/decode integration-specific token records. Credential keys are namespaced:

```text
homeos.<integration>.<account/device/scope>.<kind>
```

Examples:

- `homeos.tapo.default.cloud-password` (only if the user explicitly chooses to retain it for reauth)
- `homeos.hive.<username-hash>.tokens`
- `homeos.hive.<username-hash>.device-registration`
- `homeos.ring.<hardware-id>.refresh-token`
- `homeos.ring-bridge.default.bearer-token`
- `homeos.ai.<provider>.api-key`

### Rules

1. SQLite is not a secret store.
2. Secrets are redacted from logs, diagnostics, events and AI payloads.
3. Token updates are atomic: write new token record before deleting/overwriting old material where the persistence API permits.
4. Reauth-required is a user-visible health state, not a silent retry loop.
5. The exact Keychain accessibility is chosen for background-limited operation: `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` where permitted, with physical-device validation because TrollStore entitlements may affect behaviour.

---

## 11. Persistence architecture

GRDB is used for structured cache/history/settings. It is not used for secrets.

```mermaid
erDiagram
    HOMES ||--o{ ROOMS : contains
    HOMES ||--o{ INTEGRATION_INSTANCES : has
    ROOMS ||--o{ DEVICES : groups
    INTEGRATION_INSTANCES ||--o{ DEVICES : owns
    DEVICES ||--o{ DEVICE_STATES : snapshots
    DEVICES ||--o{ EVENTS : emits
    INTEGRATION_INSTANCES ||--o{ EVENTS : reports
    DEVICES ||--o{ COMMANDS : targets
    EVENTS ||--o{ ACTIVITY_LOG : projects
```

Initial tables:

| Table | Purpose |
|---|---|
| `homes` | normally one default home, but schema does not hard-code one forever |
| `rooms` | user grouping and ordering |
| `integration_instances` | kind, display name, config JSON excluding secrets, enabled flag, health JSON |
| `devices` | stable identity, room, names/model metadata, capability JSON, integration metadata |
| `device_states` | latest state JSON + timestamps; history optional/pruned |
| `events` | typed event stream with integration/device IDs, timestamps, payload JSON |
| `commands` | command audit and result; payload JSON excluding secrets |
| `settings` | non-secret app/core settings |
| `ai_pending_confirmations` | deterministic pending action payloads and expiry |

Migrations are versioned. JSON columns are acceptable for capability/state extensibility, but stable IDs, timestamps and indexes are relational. Event history is pruned by count/age to protect memory/storage.

### Offline cache and resume

On launch/foreground:

1. load cached devices/states/events immediately;
2. mark states stale until refresh succeeds;
3. start/restart adapters;
4. refresh integrations in parallel but with per-adapter serialization;
5. persist refreshed state and append events only for meaningful changes/errors.

---

## 12. Event pipeline

```mermaid
flowchart LR
    AD[Adapters] --> AE[AdapterEvent]
    AE --> M[AdapterManager]
    M --> N[Normalize/persist]
    N --> EB[HomeEventBus]
    EB --> UI1[Frontend stream]
    EB --> UI2[CLI tail]
    EB --> AL[ActivityLog projection]
    N --> DB[(events/device_states)]
```

`HomeEventBus` is an actor using one continuation per subscriber. It does not use Combine as a hard requirement because AsyncStream is sufficient and iOS 15-safe. Events are value types and `Sendable`.

Core event kinds:

- device added/updated/removed;
- device state changed;
- adapter health changed;
- command accepted/completed/failed;
- Ring motion/ding event;
- camera snapshot/stream availability changed;
- AI confirmation requested/approved/rejected/expired;
- bridge connected/disconnected/degraded;
- diagnostic error (redacted).

Events must have monotonically sortable timestamps and stable IDs. Duplicate cloud notifications are either coalesced or marked as updates using the HA/ring-doorbell event-key behaviour.

---

## 13. Networking, retry and lifecycle

### HTTP abstraction

`HTTPClient` protocol supports request/response plus streaming/download where required. `URLSessionHTTPClient` is the production implementation. Test implementations can queue deterministic responses/errors.

Common behaviour:

- per-integration timeouts match HA evidence (Tapo 5s, Hive 5s; Ring conservative defaults);
- retry only transient/network/rate-limit/retryable device errors;
- authentication errors do not get blind retries;
- retries use capped exponential backoff plus jitter for cloud adapters;
- device-local retries follow the pinned library semantics more closely (initial attempt plus bounded retries, short backoff);
- no unlimited parallel writes; adapter-level serializers protect devices/cloud accounts.

### UDP/local-network abstraction

Tapo discovery initially uses BSD UDP sockets behind `TapoDiscoveryService`. The upstream protocol needs one unconnected datagram socket that sends broadcast probes and receives unicast replies from multiple device endpoints; `NWConnection` is connected-endpoint oriented and does not model that lifecycle directly. This is an intentional implementation refinement of the earlier Network.framework preference, not a bypass of platform privacy: iPad local-network permission and broadcast behaviour still require real-device validation. Discovery failure never blocks manual-IP control.

### Foreground lifecycle

The core exposes explicit hooks rather than depending on UIKit directly:

```swift
func applicationDidEnterForeground() async
func applicationDidEnterBackground() async
```

The SwiftUI frontend calls these. On foreground, adapters resume and refresh. On background, timers/polling tasks are suspended where possible; the core does not promise continued execution.

---

## 14. AI architecture

```mermaid
flowchart TB
    U[User natural language] --> AI[AIAssistantService]
    AI --> RED[Redaction + prompt builder]
    RED --> PR[LLMProvider protocol]
    PR --> OA[OpenAICompatibleProvider]
    PR --> AN[AnthropicProvider]
    PR --> MOCK[MockProvider tests]
    PR -->|tool calls| TR[ToolRegistry]
    TR --> VAL[Capability/command validation]
    VAL --> POL{Sensitive or bulk?}
    POL -->|no| EXEC[HomeController execute]
    POL -->|yes| CONF[PendingConfirmation]
    CONF --> USER[User confirmation through facade]
    USER --> EXEC
    EXEC --> SUMMARY[Structured result + summary]
```

### Provider abstraction

Providers are HTTPS clients only. No on-device model. Initial shapes:

- OpenAI-compatible chat/tool-calling endpoint;
- Anthropic messages/tool-use endpoint;
- mock provider for deterministic tests.

Provider keys live in Keychain. Models/endpoints are user-configurable non-secret settings.

### Tool registry

Tools are generated from live capability evidence, not a static list of everything imaginable:

- list homes/rooms/devices;
- get device state;
- execute a validated command;
- summarize events;
- refresh stale devices/integrations;
- inspect adapter health.

Device names/capabilities/state values are the only home data sent to the provider. Credentials, exact token data, local secret paths and bridge auth tokens are structurally excluded by constructing redacted AI snapshots rather than filtering logs afterward.

### Safety policy

The model never gets the final say on sensitive actions. HomeCore applies deterministic policy:

- thermostat/hot-water changes → confirmation required;
- security-sensitive Ring actions such as intercom unlock/siren → confirmation required;
- commands affecting multiple devices or rooms → confirmation required;
- unsupported capability → deterministic rejection;
- malformed model tool arguments → validation error, no command execution;
- pending confirmations expire and are auditable.

A confirmation contains a human-readable summary plus exact canonical command payloads. Approval executes the stored canonical commands, not whatever the model later claims it meant.

---

## 15. HomeController facade

The public API is intentionally small. It is the only surface the frontend needs.

```mermaid
classDiagram
    class HomeController {
      +start()
      +stop()
      +homes()
      +rooms()
      +devices()
      +devices(in: Room)
      +device(id:)
      +deviceStream()
      +eventStream()
      +adapterHealthStream()
      +execute(command:on:)
      +refreshAll()
      +refreshIntegration(id:)
      +configureTapo(...)
      +configureHive(...)
      +configureRing(...)
      +configureBridge(...)
      +configureHomeAssistant(...)
      +applicationDidEnterForeground()
      +applicationDidEnterBackground()
    }
    class AIAssistantService {
      +ask(prompt)
      +confirm(id)
      +reject(id)
      +pendingConfirmations()
    }
    HomeController --> AIAssistantService
```

Implementation rules:

- facade methods return value types safe for UI use;
- streams are AsyncStream on iOS 15;
- no UIKit/SwiftUI types in HomeCore;
- errors are typed/user-actionable, with underlying diagnostics kept internal/redacted;
- direct construction of adapters is possible in the CLI for real-device testing.

---

## 16. CLI design

`homecore-cli` exists to validate real devices before the UI. It is not the product UX.

Planned commands:

```text
homecore-cli tapo discover
homecore-cli tapo login --username ... --host ...
homecore-cli tapo list
homecore-cli tapo control <device> on|off|brightness|color|temp

homecore-cli hive login
homecore-cli hive list
homecore-cli hive heating <device> status|set|boost
homecore-cli hive hotwater <device> status|mode|boost

homecore-cli ring login
homecore-cli ring list
homecore-cli ring events
homecore-cli ring snapshot <device>
homecore-cli bridge serve-config / test

homecore-cli devices list
homecore-cli events tail
homecore-cli ai ask "..."
homecore-cli ai confirm <id>
```

Credentials come from interactive prompts or Keychain lookups. `.env` may be used by the bridge only; integration passwords are never written to repo files.

---

## 17. Optional bridge design

The bridge lives under `/bridge` and is implemented only for Ring justification.

```mermaid
flowchart LR
    IPAD[iPad HomeCore RingBridgeClient] <-->|HTTPS/HTTP + bearer token, LAN| API[Bridge API]
    API --> AUTH[Ring auth/session]
    API --> EVENTS[Push receiver\nmotion/ding]
    API --> MEDIA[Live/recording/snapshot manager]
    EVENTS --> BUF[(missed event buffer)]
    MEDIA --> FF[ffmpeg/copy/transcode]
    FF --> HLS[/HLS playlist + segments/]
```

### API shape

Initial endpoints can remain simple:

- `GET /health`
- `GET /events?since=...`
- `WS /events` for foreground streaming
- `POST /streams/:deviceId/start`
- `DELETE /streams/:deviceId`
- `GET /streams/:deviceId/playlist.m3u8`
- `GET /snapshots/:deviceId`

Exact implementation is validated against `ring-client-api` docs/tests. Token auth is required on every endpoint except perhaps a localhost-only health check, depending on binding mode.

### Operational constraints

- `.env.example`, never real `.env` in git;
- random `BRIDGE_TOKEN`;
- bind to LAN or localhost explicitly;
- no public webhook requirement for the unofficial baseline;
- ffmpeg binary is external/documented;
- Docker is optional, not required;
- if the bridge is off, Tapo/Hive are unaffected and Ring is explicitly degraded.

---

## 18. Testing and verification strategy

### Unit/fixture tests

| Area | Test strategy |
|---|---|
| capability validation | valid/invalid command matrix; no invented capabilities |
| KLAP crypto | deterministic synthetic vectors generated from documented algorithm; session signature/sequence/decryption round trips |
| AES securePassthrough | RSA/AES round-trip and malformed response handling using synthetic vectors |
| Tapo smart protocol | synthetic fixture JSON shaped like component_nego/get_device_info; request batching/error mapping |
| Hive payload mapping | adapted anonymized MIT pyhive fixture, with attribution/license note |
| Hive auth | deterministic mocked Cognito responses; SRP vectors where feasible; token expiry/refresh logic |
| Ring auth/device mapping | adapted MIT ring-client-api fixtures and scripted HTTP responses |
| persistence | migration, write/read, event pruning, no-secret audit |
| event bus | multiple subscribers, close/ cancellation, ordering |
| AI tools | mock provider, schema validation, sensitive confirmations, credential leakage tests |

### Integration-style tests without real devices

- scripted HTTP server/session mocks;
- adapter-level refresh failure isolation;
- refresh-after-command ordering;
- reauth state transitions.

### Real-device gates

The CLI must be used against the user's real devices before claiming live support:

1. Tapo discovery/manual host + login + read state + power toggle + bulb brightness/colour if available;
2. Hive login/SMS/device registration + whole-home parse + heating/hot-water command + verified refresh;
3. Ring login/2FA + device list + snapshot/history metadata + bridge event test;
4. optional HA server if configured;
5. physical iPad Keychain/foreground lifecycle/memory smoke test.

### Build verification

- `swift build` and `swift test` on macOS;
- `xcodebuild` compile for `generic/platform=iOS` with `IPHONEOS_DEPLOYMENT_TARGET=15.0` in CI;
- physical iPad runtime validation is still required and documented honestly in `docs/progress.md`.

---

## 19. Key decision log

| Decision | Rationale | Rejected alternative |
|---|---|---|
| One HomeCore library target | simpler/faster on old Intel Mac; access control is enough initially | many SPM modules before evidence |
| GRDB exact pin | maintained SQLite layer with migrations; iOS 15 deployment compatible | raw SQLite C API or Core Data complexity |
| BigInt exact pin | required for Cognito SRP modular exponentiation | hand-written bignum or huge crypto dependency |
| Tapo direct local first | HA proves mature local behaviour; no bridge needed | routing through HA or user server |
| TPAP unsupported initially | pinned HA/python-kasa matrix does not support it; detect honestly | half-implement SPAKE2+ before basic control works |
| Hive cloud only | no credible local control path; HA is cloud polling | claiming local hub access |
| Ring split native + bridge | native REST/auth feasible; push/WebRTC/A8 video are not | pretending fully native Ring events/live view are simple |
| HLS bridge output | AVPlayer-compatible and simpler for frontend/A8 | embedding WebRTC/ffmpeg in HomeCore |
| HA optional adapter | useful user option, never mandatory | embedding/running HA |
| AsyncStream event bus | iOS 15-safe, small, testable | Observation framework (iOS 17) or unnecessary Combine dependency |
| AI confirmation outside model | deterministic safety boundary | trusting model judgement for heating/security/bulk actions |
| Keychain only for secrets | correct Apple security boundary | SQLite/env files for tokens |
| Foreground-centred core | matches iOS reality | background promises iOS cannot fulfil |

---

## 20. Implementation milestones

1. Package foundation: domain, credential protocol, HTTP abstraction, event bus, persistence, facade skeleton.
2. Tapo fixture-backed local adapter: KLAP first, AES securePassthrough next, discovery/manual host, CLI validation.
3. Hive fixture-backed cloud adapter: Cognito SRP/device auth, whole-home parsing, heating/hot-water writes, CLI validation.
4. Ring native adapter: auth/session/devices/media metadata, then bridge service for events/live/snapshots.
5. Home Assistant optional adapter.
6. AI provider layer and deterministic confirmations.
7. iOS build/IPA script/CI/progress and frontend contract documentation.

No milestone is “done” merely because it compiles; progress docs must distinguish fixture-tested, live-tested and untested behaviour.
