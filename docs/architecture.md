# HOMEos architecture

**Date:** 2026-12-10  
**Branch:** `architecture/core` when committed  
**Target:** iPad mini 4 (A8, 2 GB RAM), iPadOS 15.8 maximum, deployment target iOS/iPadOS 15.0  
**Primary behavioural references:** Home Assistant core commit `0d4b17d2527c431d554a4afa99515e45317500d4` and the exact integration dependency pins documented in `docs/research.md`

This document is the implementation contract for the backend/core, with a concise description of the now-implemented app shell in section 14A. The detailed backend/UI boundary remains `docs/frontend-contract.md`; the normative visual/interaction authority is `docs/design/design-system.md`.

---

## 1. Fixed inputs and design principles

### Fixed inputs

1. iOS/iPadOS 15.0 deployment target; no Observation framework, no modern-only SwiftUI APIs inside HomeCore.
2. Native Swift only in the app core. No web views or browser-based logic.
3. The iPad cannot be assumed to run in the background. Event persistence and foreground resume refresh are first-class.
4. There is no server or bridge of any kind. Tapo, Hive and Ring must connect directly from Swift inside the iPad app; unavailable ecosystem features are exposed honestly as unsupported/degraded.
5. Home Assistant core is the behavioural source of truth for Tapo, Hive and Ring:
   - TP-Link: `python-kasa[speedups]==0.13.0` behind HA's `tplink` integration;
   - Hive: `pyhive-integration==1.0.10` behind HA's `hive` integration;
   - Ring: `ring-doorbell==0.11.0` behind HA's `ring` integration.
6. HOMEos does not run, embed or require Home Assistant. Home Assistant core and its pinned integration libraries are behavioural references only.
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
        UI["SwiftUI app shell\n(dashboard, detail, Ask bar)"]
        AC["HomeAppCore package\nmain-actor HomeStore"]
        HC["HomeCore Swift package\nfacade + adapters + persistence + AI"]
        KC["Keychain\n(credentials/tokens)"]
        DB[("SQLite\nGRDB cache/history/settings")]
        UI <-->|value presentations + narrow actions| AC
        AC <-->|HomeController API, AsyncStream| HC
        HC <-->|secrets only| KC
        HC <-->|non-secret state/history| DB
    end

    subgraph LAN["Home LAN"]
        TAPO["TP-Link Tapo devices\nKLAP/AES/XOR over LAN"]
    end

    subgraph Internet["Internet services"]
        HIVE["Hive Beekeeper cloud\nreverse-engineered"]
        RING["Ring cloud\nreverse-engineered baseline"]
        LLM["AI provider\nOpenAI-compatible or Anthropic"]
    end

    HC <-->|direct local control| TAPO
    HC <-->|direct cloud polling/control| HIVE
    HC <-->|direct cloud polling/control| RING
    HC <-->|redacted capability/state tools| LLM
```

Every integration connection terminates in HomeCore on the iPad. There is no HOMEos service, Home Assistant server, relay, bridge or always-on helper. Features that cannot be implemented inside that boundary — most importantly dependable background/screen-off Ring realtime push — are absent or degraded capabilities rather than hidden server dependencies. Ring foreground push and endpoint-native WebRTC live view are not categorically impossible after the 2026-12-15 spike, but they remain unvalidated experimental work and are not part of the supported baseline.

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
    Ring/                # native Ring implementation
    Persistence/         # GRDB schema, repositories, migrations
    Credentials/         # credential model + protocols + keychain implementation
    Events/              # event bus, activity log projection
    Networking/          # HTTP/UDP abstractions, retry, timeout
    AI/                  # provider protocol, tools, confirmation pipeline
    HomeController.swift # public facade
  HomeAppCore/
                         # main-actor app model: HomeStore command pipeline,
                         # app-local favourites, sorting/grouping, sample data
  HomeCoreCLI/           # testable CLI implementation used by homecore-cli
  homecore-cli/
    Commands/            # test/debug commands for real-device validation
App/                     # iPad SwiftUI app target (Xcode project, not SPM)
  Shell/                 # dashboard, navigation, tiles, summary capsules, settings
  DeviceDetail/          # capability detail surfaces and pill-slider controls
  Activity/              # activity timeline projection
  AskHome/               # Ask HOMEos command bar and confirmation flow
  Integrations/          # integration list/detail/authentication UI
  HiveSchedules/         # adapter-specific weekly schedule editor boundary/UI
  DesignSystem/          # serialized theme tokens, grid math, symbols, contrast
  Diagnostics/           # advanced backend diagnostics surface
Tests/
  HomeCoreTests/
    Fixtures/
      tapo/              # clearly labelled synthetic protocol fixtures
      hive/              # adapted MIT pyhive fixture data + attribution
      ring/              # adapted MIT ring-client-api fixture data + attribution
  HomeAppCoreTests/      # app-model command/snapshot pipeline tests
HOMEosTests/             # app-target unit tests (Swift Testing)
HOMEosUITests/           # XCUIApplication shell/geometry tests on --sample-ui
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

`DeviceID` is a stable value type composed of integration ID and native device ID. It must remain stable across IP changes. For Tapo, use device ID/MAC from discovery/device info. For Hive, use product/device IDs. For Ring, use Ring's stable device API ID.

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
| `camera` | snapshot/live-stream/recording support flags | capability metadata only; no decoding in HomeCore |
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
    case setHeatOnDemand(Bool)
    case setLightEffect(name: String, brightness: Int?)
    case clearLightEffect
    case setCameraLight(Bool)
    case setSiren(Bool)
}
```

Every command returns `CommandResult` with:

- accepted/rejected outcome;
- device ID and command echo;
- whether a refresh was scheduled/performed;
- integration-specific diagnostic code, if any;
- no credential or raw secret material.

Sensitive commands are not blocked at this layer; they are marked sensitive and intercepted deterministically in the AI/UI workflow before adapter execution. Examples: thermostat/hot-water changes, heating boost, Heat on Demand and siren on/off; bulk AI actions are gated by the approval pipeline even when individual commands are ordinary.

---

## 5. Adapter architecture

```mermaid
flowchart TB
    UI[Frontend / CLI] --> HC[HomeController]
    HC --> REG[AdapterRegistry]
    REG --> TAPO[TapoAdapter\nactor-isolated]
    REG --> HIVE[HiveAdapter\nactor-isolated]
    REG --> RING[RingAdapter\nnative cloud polling/control]
    TAPO --> BUS[HomeEventBus]
    HIVE --> BUS
    RING --> BUS
    HC --> STORE[(Persistence)]
    HC --> CREDS[CredentialStore]
```

### Adapter protocol

```swift
public protocol IntegrationAdapter: Sendable {
    var integrationID: IntegrationID { get }
    var kind: IntegrationKind { get }
    var isStarted: Bool { get async }
    var healthSnapshot: AdapterHealth { get async }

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

`AuthenticationContinuation` is either authenticated, requires password/2FA/SMS input, or failed with a user-actionable error. It never includes raw access tokens in public UI-facing models.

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

This is critical for honest UX. For example, Ring can be `degraded` with native devices working while realtime push/live view remain unavailable in the supported baseline. Even if the experimental foreground-alert/live-view paths later validate, background realtime cannot be promised. When normal adapter operation definitively detects rejected or expired credentials, the adapter suspends its polling loop until interactive authentication succeeds, preventing expired credentials from generating continuous cloud/local request failures. User-initiated authentication prompts, cancellations or failed replacement sign-ins do not by themselves pause an existing working session.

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

Temperature-unit handling is isolated at the adapter boundary. HomeCore state, commands and schedule values remain canonical Celsius; because HA/pyhive label raw heating values with the Hive account `temperatureUnit`, a Fahrenheit account is converted on read/write. The hard-coded 5–32 °C heating limits remain physical Celsius bounds. This needs real-account validation because the pinned fixture account is Celsius.


### Weekly schedules

Heating/TRV and hot-water schedules are implemented as adapter-specific `HiveSchedulingAdapter` helpers rather than generic capabilities. The API reads and replaces normalized whole-week `HiveWeeklySchedule` values. It preserves the constraints evidenced by the supplemental MIT-licensed `pyhive-integration 2.0.0b5` schedule implementation: exactly seven lowercase days, non-empty slot lists, unique minute offsets in `0..<1440`, heating `target` values and hot-water `ON`/`OFF` status values. Schedule JSON is nested in the Beekeeper state write rather than stringified.

Writes are deliberately conservative: validate the complete week and heating temperature range, replace the whole week in one request, force a whole-home refresh and compare the stored week exactly because upstream pyhive warns Hive can echo success while ignoring schedule writes. A mismatch throws; callers must not treat the write as applied. Account-minute offsets remain local-time values annotated with the account timezone; temperature conversion stays at the Celsius/Fahrenheit wire boundary.

### Holiday mode

Hive holiday mode is account/home-level state exposed separately from `/nodes/all`; it is deliberately not represented as a device capability or `DeviceCommand`. The clean-room wire shape is based on the MIT-licensed Pyhass/Pyhive [PR #149](https://github.com/Pyhass/Pyhive/pull/149) and its 1.0.x [PR #194](https://github.com/Pyhass/Pyhive/pull/194), where the endpoint shape was evidenced from Hive web traffic and the upstream author reported live-account scheduling/cancellation/expiry checks. Those are upstream claims, not HOMEos live validation.

The endpoint is `GET/POST/DELETE /1.0/holiday-mode` using the same Beekeeper headers, token handling, five-second timeout and unauthorized re-authentication/retry discipline as other Hive requests. GET returns object fields including `active`, `enabled`, epoch-millisecond `start`/`end` and `temperature`; unknown fields are ignored. POST sends exactly `{"start": <epoch-ms>, "end": <epoch-ms>, "temperature": <value>}` and replaces the current window. DELETE sends an empty JSON object body `{}`. Empty or near-empty write responses are accepted and then verified rather than interpreted as state.

`HiveHolidayMode` preserves the raw active/enabled distinction while deriving presentation status as active > scheduled (`enabled && !active`) > off, matching the MIT-licensed Hive Custom Component [PR #222](https://github.com/Pyhass/Hive-Custom-Component/pull/222). Optional missing/null window and temperature fields remain absent rather than being invented; malformed or empty reads fail. Start/end are absolute instants and do not use account-timezone conversion. HomeCore validates `end > start` and the physical 5–32 °C heating range, canonicalizes Celsius internally and converts only at the Fahrenheit-labelled wire boundary as schedules/thermostats do. Upstream PR evidence says Hive's cloud accepted a past start even though Hive's app UI forbade it, so no additional start-must-be-future rule is invented; the core window invariant remains end-after-start.

After an accepted schedule/cancel write the adapter forces a whole-home refresh, consistent with other Hive writes, then performs an authoritative holiday-mode GET verification. Scheduling compares stored epoch-millisecond window endpoints and temperature within centi-degree round-trip tolerance; cancellation requires both booleans false. Verification failure throws so the caller cannot falsely present success. PR #222 reports that Hive can take minutes to flip active/off around transitions and uses repeated refreshes in Home Assistant; HOMEos nevertheless keeps the write API conservative and synchronous: an immediate mismatch is reported as failure rather than hidden as success, and callers can read the truthful state later. This endpoint behaviour is scripted-fixture verified only in HOMEos at present.

Explicitly out of the first Hive capability scope: `nathermostat` (present in the fixture but absent from pinned HA's supported product map), Sense smoke/CO/glass/bark detection, siren/alarm control, standalone hub diagnostics and Hive actions. These must be added deliberately with accurate capability types rather than pretending they are motion, power or thermostat features.

---

## 8. Ring adapter design

Ring is a native reverse-engineered cloud client. There is no bridge-assisted mode.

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

### Event and media limits

Ring motion/ding events come from cloud history polling and are delayed; they are not realtime push. Snapshot and recording metadata/download support is limited by connectivity, subscription, Ring Edge/end-to-end encryption and Ring service behaviour. WebRTC live view is not implemented. The 2026-12-15 evidence spike shows that an endpoint-native WebRTC design does not require a HOMEos server or transcoder and can compile/link for iOS 15 arm64, but physical iPad/Ring validation, packaging and legal review are still missing. The frontend must therefore continue to hide or disable live-view controls instead of implying availability.

End-to-end encrypted Ring video is detected/reported unsupported rather than mis-decoded.

## 9. Credential architecture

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
- `homeos.ai.<provider>.api-key`

### Rules

1. SQLite is not a secret store.
2. Secrets are redacted from logs, diagnostics, events and AI payloads.
3. Token updates are atomic: write new token record before deleting/overwriting old material where the persistence API permits.
4. Reauth-required is a user-visible health state, not a silent retry loop.
5. The exact Keychain accessibility is chosen for background-limited operation: `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` where permitted, with physical-device validation because TrollStore entitlements may affect behaviour.

---

## 10. Persistence architecture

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
| `devices` | stable identity, room, names/model metadata, capability/state JSON, integration metadata |
| `events` | durable activity events with integration/device IDs, timestamps, payload JSON |
| `commands` | command audit and result; payload JSON excluding secrets |
| `settings` | non-secret app/core settings |
| `ai_pending_confirmations` | deterministic pending action payloads and expiry |

Migrations are versioned. JSON columns are acceptable for capability/state extensibility, but stable IDs, timestamps and indexes are relational. File-backed databases use SQLite WAL journal mode; the in-memory test database keeps GRDB's default non-persistent behaviour. Event history is pruned to the newest 1,000 events within seven days and command history to the newest 500 results within 30 days to protect memory/storage.

### Offline cache and resume

On launch/foreground:

1. load cached devices/states/events immediately;
2. mark states stale until refresh succeeds;
3. start/restart adapters; a stopped adapter's successful `start()` performs its initial sync;
4. manually refresh only adapters that were already running, in parallel but with per-adapter serialization, avoiding duplicate start-plus-refresh syncs;
5. retry failed starts only when the adapter reports `.offline` health, at the adapter's `retryAt` deadline while the app remains foregrounded; authentication/configuration/unsupported states require user action and are not automatically retried;
6. persist refreshed device rows only when their semantic content changes, and append durable events only for meaningful lifecycle/command/health/error activity.

---

## 11. Event pipeline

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

`HomeEventBus` is an actor using one continuation per subscriber. It does not use Combine as a hard requirement because AsyncStream is sufficient and iOS 15-safe. Events are value types and `Sendable`. Subscriber buffering is bounded instead of AsyncStream's default unbounded buffering: facade subscribers retain the newest 500 events by default, adapter-event subscribers retain the newest 100, and health subscribers retain only the latest health. Slow consumers can therefore miss intermediate live events but cannot grow memory indefinitely; snapshots and bounded persisted history remain the recovery path.

Core event kinds:

- device updated/removed;
- device state changed;
- adapter health changed;
- integration added/updated/removed;
- room added/updated/removed;
- live-only loading state changed;
- command accepted/completed/failed;
- Ring motion/ding event;
- AI confirmation requested/approved/rejected/expired;
- diagnostic error (redacted).

Events must have monotonically sortable timestamps and stable IDs. Facade lifecycle, command, integration-health, Ring-history, AI-confirmation, room and diagnostic events are persisted as activity history. Device metadata/state invalidations and ephemeral loading transitions are live-only: they are published to subscribers so the UI re-reads snapshots, but they do not create rows in the durable activity feed. Device persistence is likewise conditional on semantic change, ignoring `state.updatedAt`, so timestamp-only polling noise neither rewrites SQLite nor fills activity history. Adapter health broadcasts are semantic change notifications: unchanged state/message/retry-presence/capability-set updates refresh the current health snapshot but do not emit another `.adapterHealthChanged` activity event. Duplicate cloud notifications are either coalesced or marked as updates using the HA/ring-doorbell event-key behaviour.

---

## 12. Networking, retry and lifecycle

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

The SwiftUI frontend calls these. On foreground, adapters resume and refresh; transiently offline starts retry at their health deadlines while foregrounded. On background, pending retries, timers and polling tasks are suspended where possible; the core does not promise continued execution.

---

## 13. AI architecture

```mermaid
flowchart TB
    U[User natural language] --> AI[AIAssistantService]
    AI --> RED[Redacted snapshot builder]
    RED --> PR[AICommandProvider protocol]
    PR --> OA[OpenAICompatibleAIProvider]
    PR --> AN[AnthropicAIProvider]
    PR --> MOCK[Scripted providers in tests]
    PR -->|structured command JSON| PARSE[Deterministic command parser]
    PARSE --> VAL[Capability/command validation]
    VAL --> POL{Sensitive or multiple commands?}
    POL -->|no| EXEC[HomeController execute]
    POL -->|yes| CONF[Durable pending confirmation]
    CONF --> USER[User approval/rejection]
    USER --> EXEC
    EXEC --> SUMMARY[Structured result + activity events]
```

### Provider abstraction

Providers are HTTPS-only clients. No on-device model or plaintext custom endpoint is permitted. Implemented shapes:

- `OpenAICompatibleAIProvider` for OpenAI-compatible chat completions with JSON-object responses;
- `AnthropicAIProvider` for Anthropic messages text responses;
- scripted providers for deterministic tests.

Providers return one structured proposal containing a summary and concise command JSON. The first implementation is intentionally one-shot rather than a conversational/multi-step tool loop. Provider keys live in Keychain behind `AICredentialKeys`; models and the OpenAI-compatible endpoint are user-configurable non-secret settings behind `AISettingsKeys`. `HomeController` exposes the narrow configuration boundary used by the app: safe occupancy-only configuration snapshots, validated non-secret settings updates, credential-store key writes, and `makeConfiguredAIAssistantService()` construction without leaking key bytes into app state.

### Redacted snapshot and command validation

The provider receives a freshly constructed redacted snapshot: home/room/device names, opaque per-request device references, integration kinds, capability constraints, state values, connectivity/staleness and adapter-health states. It does not receive canonical device IDs, native IDs/serials, integration metadata, credential-store keys, tokens, usernames, passwords or local network addresses.

The model never gets the final say. HomeCore applies deterministic policy:

- thermostat/hot-water and siren changes → confirmation required;
- proposals containing multiple commands → confirmation required;
- unknown opaque device reference → deterministic rejection;
- unsupported capability or invalid values → deterministic rejection;
- malformed provider command JSON → validation error, no command execution;
- proposals are capped at 10 commands;
- pending confirmations expire after five minutes by default and are auditable.

A confirmation contains a human-readable summary plus exact canonical command payloads. Approval revalidates and executes the stored canonical commands, not whatever the model later claims it meant.

---

## 14. HomeController facade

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
      +eventStream()
      +execute(command:on:)
      +refreshAll()
      +refreshIntegration(id:)
      +integrations()
      +integration(id:)
      +adapter(id:)
      +configureIntegration(...)
      +signOutIntegration(id:)
      +removeIntegration(id:signOutFirst:)
      +createRoom(name:sortOrder:)
      +renameRoom(id:to:)
      +deleteRoom(id:)
      +assignDevice(_:to:)
      +loadingState()
      +makeAIAssistantService(provider:confirmationLifetime:)
      +applicationDidEnterForeground()
      +applicationDidEnterBackground()
    }
    class AIAssistantService {
      +propose(prompt:)
      +pendingConfirmations()
      +confirmation(id:)
      +approve(id:)
      +reject(id:)
    }
    HomeController ..> AIAssistantService : creates with facade/persistence
```

Implementation rules:

- facade methods return value types safe for UI use;
- streams are AsyncStream on iOS 15;
- no UIKit/SwiftUI types in HomeCore;
- errors are typed/user-actionable, with underlying diagnostics kept internal/redacted;
- direct construction of adapters is possible in the CLI for real-device testing.

---

## 14A. App shell architecture

The iPad app target now implements the product shell on top of the facade. Three layers have deliberately different responsibilities:

```mermaid
flowchart TB
    VIEWS["App/ SwiftUI views\nshell, detail, activity, Ask, integrations, settings"]
    SM["HomeStoreShellModel (App)\ncaches ShellPresentationFactory output\n+ narrow ShellActions write surface"]
    STORE["HomeStore (HomeAppCore)\n@MainActor command pipeline"]
    COORD["Narrow coordinators\nintegrations, Ask, AI settings, Ring media"]
    HC["HomeController facade (HomeCore)"]
    VIEWS -->|observes presentations,\nsends explicit actions| SM
    VIEWS -->|explicit operations only| COORD
    SM -->|reads snapshots, forwards writes| STORE
    STORE --> HC
    COORD --> HC
```

### Responsibilities

- **HomeCore** owns all backend truth: adapters, persistence, credentials, the AI provider/confirmation pipeline, health and events. It stays free of SwiftUI/UIKit.
- **HomeAppCore** (`HomeStore`) is the single main-actor application model. It subscribes to `eventStream()` before seeding initial snapshots, treats every event as an invalidation hint rather than a payload, coalesces bursts (trailing-edge, about 200 ms) and re-reads authoritative controller snapshots. It owns the write path: validation, duplicate prevention, sensitive-command gating, optimistic pending overlays with bounded timeout/rollback, and post-execution reconciliation against confirmed snapshots. App-local favourites are persisted in UserDefaults because HomeCore has no favourite model yet — a recorded contract gap, not backend state.
- **The app shell** (`App/`) renders pure value presentations computed by `ShellPresentationFactory` on snapshot invalidation rather than inside every `body` evaluation, and reaches the backend only through the narrow `ShellActions`/coordinator surfaces. Views never receive adapters, persistence, credentials or provider objects.

### Ring media boundary

Ring camera media uses the same narrow-coordinator rule rather than giving views an adapter. `RingMediaCoordinator` is the main-actor view boundary; `RingMediaService` owns the documented adapter-specific snapshot/history/recording helper access through a small backend protocol, fetch deduplication, cancellation, ImageIO downsampling and memory-only caching. Decoded snapshots are capped at 32 MB and compressed source bytes/event history are separately bounded; nothing is written to SQLite or media files. Snapshot/history work starts only for visible tiles/detail or explicit refresh — there is no media polling loop — and disappearing views cancel unused in-flight work. App backgrounding explicitly clears memory-only media and foregrounding restarts only still-visible demand. If a refresh fails after an earlier snapshot, that prior image may deliberately remain attached as explicitly stale evidence so failure truth is not erased; those invisible stale-image references share a separate 8 MB byte budget, are replaced by newer media and are cleared on backgrounding. Signed recording URLs are fetched only after an explicit play action, are never cached/published/logged as copy or exposed to SwiftUI rows, and the playback owner hands the validated HTTPS URL directly into native AVKit playback. Ring event rows remain explicitly delayed cloud history, live view remains unavailable rather than implied, and Ring-reported subscription/Edge/end-to-end-encryption metadata is surfaced as availability uncertainty rather than hidden or overclaimed as a hard guarantee.

### Single write path

There is exactly one `HomeStore` per running app, created once at startup against the one `HomeController`. Every device write — tile power toggles, detail controls, sensitive confirmations — enters through `HomeStore.submitCommand`; sensitive commands (thermostat/hot-water/boost/Heat-on-Demand/siren) produce a single-use `.confirmationRequired` request that only `approveSensitiveCommand(id:)` can execute, so confirmation UI is bound to the exact request shown. AI-approved execution uses the separate `executeExternallyApprovedCommand` path, which exists only for callers that already durably recorded user approval (the AI confirmation pipeline); it still routes through the same validation, duplicate prevention, pending presentation and error reconciliation, and never creates a second implicit confirmation.

Hive weekly schedules are the documented adapter-specific exception rather than a second implicit device-command path. They are `HiveSchedulingAdapter` value APIs, not capabilities or `DeviceCommand`s, so `App/HiveSchedules/` confines the cast to `HomeControllerHiveScheduleBackend` and exposes only whole-week load/replacement values to the schedule coordinator. Views still receive no adapter, credential, persistence or controller object. Opening a schedule uses the adapter-specific forced `refreshScheduleData()` read rather than a recently coalesced poll snapshot, and replacement performs fresh pre-write validation plus forced post-write exact verification in HomeCore. A successful replacement returns the post-verification device snapshot so mode/range context is refreshed rather than reused from the pre-edit snapshot. Replacement remains whole-week only and is not a merge or compare-and-swap; it locally validates all seven days before review, shows the complete last-confirmed-versus-replacement week, and requires a fresh single-use explicit confirmation before the backend write/verification path runs.

### AI proposal/confirmation flow in the app

The Ask HOMEos bar is a one-shot command planner surface, not a chat feed. `AskHomeCoordinator` holds UI-local loading state only; each operation lazily constructs the configured `AIAssistantService` through `HomeController.makeConfiguredAIAssistantService(commandExecutor:)` so provider/key settings changes never leave a stale provider behind the bar. Sensitive or multi-command proposals surface as durable pending confirmations rendering the exact canonical command list for explicit approve/reject; restored pending confirmations are reloaded at dashboard appearance without contacting a provider. Provider API keys live only in Keychain behind `HomeController.setAIProviderAPIKey`; the app's settings surface sees occupancy booleans (`hasOpenAIAPIKey`/`hasAnthropicAPIKey`), never key bytes. User-configured custom endpoints must be complete HTTPS URLs without embedded credentials, because the configured key is sent to that endpoint as a bearer credential.

### Secure credential boundaries in the app

Integration authentication UI passes usernames/passwords/one-time codes/refresh tokens directly into the adapter authentication continuation through the integrations coordinator; secrets are persisted only by HomeCore behind `CredentialStore`/Keychain. App state, UserDefaults, the sample data and shell presentations carry no secrets. The exception-that-is-not-one is the app-local favourites store, which persists only opaque device IDs.

### Integration and activity projection

`IntegrationSettingsCoordinator` adapts `HomeController` integration/health snapshots for the settings UI and owns generation-safe reloading and authentication state; the shell invalidates it through the same authoritative store observations rather than copying adapter state around it. The activity timeline maps `HomeController.recentEvents(limit:)` durable history into precomputed rows (relative time and copy resolved at mapping time, no per-row timers); live-only invalidations (`.loadingStateChanged`, `.deviceUpdated`, `.deviceStateChanged`) are deliberately excluded from durable history presentation.

### Sample mode truthfulness

Launching with `--sample-ui` swaps only the shell presentation to a deterministic read-only sample snapshot used by UI tests, screenshots and layout validation. Sample mode does not imitate a backend: actions deliberately do nothing and identify themselves as read-only, the real `HomeController`/`HomeStore` still start underneath, and the diagnostics surface continues to show the live runtime. A production install never enters sample mode.

### Diagnostics

The original UIKit diagnostics controller remains in the app behind **Settings → Advanced → Diagnostics** (and as the automatic fallback if backend startup fails). It keeps the integration sign-in/refresh/sign-out, device list, event log, uptime/memory/battery/thermal counters and the `--self-test-and-exit` simulator smoke path used by `scripts/test-ios-simulator.sh`.

---

## 15. CLI design

`homecore-cli` exists to validate real devices independently of the app UI. It is not the product UX.

Implemented commands:

```text
homecore-cli login <tapo|hive|ring> [--username USER]
homecore-cli login ring --refresh-token
homecore-cli list <tapo|hive|ring> [--json]
homecore-cli control <tapo|hive|ring> <device-id-or-name> <command> [args] [--yes]
homecore-cli schedule hive <device-id-or-name> [--json]
homecore-cli schedule hive <device-id-or-name> --set-file PATH --yes
homecore-cli holiday hive [--json]
```

Passwords, verification codes and refresh tokens are collected through hidden controlling-terminal prompts, never as process arguments. Schedule read/replace validation is implemented for Hive through `homecore-cli schedule`; `homecore-cli holiday hive` is read-only and holiday-mode writes are deliberately not exposed in this milestone. Event-tail and AI commands remain future validation additions rather than implemented CLI surface. Ring snapshot/recording helpers exist on the adapter API but are not exposed as CLI commands.

Credentials come from interactive prompts or Keychain lookups. Integration passwords and tokens are never written to repository files.

---

## 16. Testing and verification strategy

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
| AI assistant | scripted providers/HTTP responses, schema validation, immediate/confirmation execution, expiry, snapshot redaction/credential-leak tests |

### Integration-style tests without real devices

- scripted HTTP server/session mocks;
- adapter-level refresh failure isolation;
- refresh-after-command ordering;
- reauth state transitions.

### Real-device gates

The CLI must be used against the user's real devices before claiming live support:

1. Tapo discovery/manual host + login + read state + power toggle + bulb brightness/colour if available;
2. Hive login/SMS/device registration + whole-home parse + heating/hot-water command + verified refresh;
3. Ring login/2FA + device list + delayed motion/ding history + snapshot/recording metadata where the account permits;
4. physical iPad Keychain/foreground lifecycle/memory smoke test.

### Build verification

- `swift build` and `swift test` on macOS;
- `xcodebuild` compile for `generic/platform=iOS` with `IPHONEOS_DEPLOYMENT_TARGET=15.0` in CI;
- physical iPad runtime validation is still required and documented honestly in `docs/progress.md`.

---

## 17. Key decision log

| Decision | Rationale | Rejected alternative |
|---|---|---|
| One HomeCore library target | simpler/faster on old Intel Mac; access control is enough initially | many SPM modules before evidence |
| GRDB exact pin | maintained SQLite layer with migrations; iOS 15 deployment compatible | raw SQLite C API or Core Data complexity |
| BigInt exact pin | required for Cognito SRP modular exponentiation | hand-written bignum or huge crypto dependency |
| Tapo direct local first | HA proves mature local behaviour; no bridge needed | routing through HA or user server |
| TPAP unsupported initially | pinned HA/python-kasa matrix does not support it; detect honestly | half-implement SPAKE2+ before basic control works |
| Hive cloud only | no credible local control path; HA is cloud polling | claiming local hub access |
| Ring direct native baseline | native REST/auth/history/control are feasible; dependable background realtime is not, and foreground push/WebRTC live video remain experimental until physical validation | pretending currently native Ring events/live view are simple or adding a forbidden server/bridge |
| No Home Assistant adapter/server | direct first-party adapters are the product requirement; HA is reference evidence only | embedding/running HA or requiring a user-run server |
| AsyncStream event bus | iOS 15-safe, small, testable | Observation framework (iOS 17) or unnecessary Combine dependency |
| AI confirmation outside model | deterministic safety boundary | trusting model judgement for heating/security/bulk actions |
| Keychain only for secrets | correct Apple security boundary | SQLite/env files for tokens |
| Foreground-centred core | matches iOS reality | background promises iOS cannot fulfil |

---

## 18. Implementation milestones

1. Package foundation: domain, credential protocol, HTTP abstraction, event bus, persistence, facade skeleton.
2. Tapo fixture-backed local adapter: KLAP first, AES securePassthrough next, discovery/manual host, CLI validation.
3. Hive fixture-backed cloud adapter: Cognito SRP/device auth, whole-home parsing, heating/hot-water writes, CLI validation.
4. Ring native adapter: auth/session/devices/history/media metadata and documented realtime/live-view limits.
5. AI provider layer and deterministic confirmations.
6. iOS build/IPA script/CI/progress and frontend contract documentation.
7. App shell: design-system foundations, `HomeAppCore` app model, integrations/detail/activity/Ask components, landscape-first dashboard shell, settings wiring and truthful summary capsules — merged through PR #67; accessibility polish merged through PR #68. The F9 visual capture harness is separate simulator-only review evidence; all physical-hardware validation remains open.

No milestone is “done” merely because it compiles; progress docs must distinguish fixture-tested, live-tested and untested behaviour. Milestone 7 is implemented and merged but not yet validated on the physical iPad mini 4, so its performance/honesty budgets remain acceptance targets rather than verified results.
