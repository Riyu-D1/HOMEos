# HOMEos frontend contract

Last updated: 2026-12-14

This document is the exact backend contract for the native SwiftUI app. It describes what exists now, what the UI may call, and what the UI must not assume. It does not add UI requirements and it does not license use of a web view, server or bridge. The first shell implementation now exists in `App/` over the app-side `HomeAppCore` model package; this contract remains the boundary that implementation is held to.

The backend target is iOS/iPadOS 15.0. HomeCore is Swift concurrency (`async`/`await` and `AsyncStream`) and contains no SwiftUI or UIKit types.

---

## 1. Startup and lifecycle

Use `HomeController` as the facade. Direct adapter access is allowed only for interactive authentication and explicitly documented adapter-specific Hive schedule/holiday-mode, Ring media and Tapo device-local automation helpers.

```swift
let controller = try await HomeController.makeDefault()
try await controller.start()
await controller.applicationDidEnterForeground()
```

`HomeController.makeDefault()` uses:

- SQLite at `HomeController.defaultDatabasePath()` — currently Application Support `HOMEos/homeos.sqlite`;
- `KeychainCredentialStore` on Apple platforms;
- an in-process `HomeEventBus`.

For tests, construct `PersistenceController()` without a path (in memory) and inject `InMemoryCredentialStore`.

Lifecycle calls:

```swift
await controller.applicationDidEnterForeground()
await controller.applicationDidEnterBackground()
```

Foreground marks cached device state stale and restarts adapters. A stopped adapter's successful `start()` performs its initial sync, so the facade does not refresh that adapter again in the same foreground pass; adapters that were already running are refreshed. If startup fails with adapter health `.offline`, the facade retries that adapter while the app remains foregrounded at the adapter's `retryAt` deadline (normally about 30 seconds, but later when a service such as Ring supplies a longer rate-limit delay); `.needsAuthentication`, `.notConfigured` and `.unsupported` states are user-action states and are not automatically retried. When normal adapter operation definitively detects rejected/expired credentials, that adapter's polling is suspended until interactive authentication succeeds; a user-initiated sign-in prompt, cancellation or mistyped replacement password does not stop polling for an existing working session. Background cancels pending start retries and stops adapter polling/work. HomeCore does not promise background execution on the iPad. Call the foreground method once after startup as well as when the scene becomes active.

`stop()` is for tests/shutdown; ordinary UI lifecycle should use the foreground/background methods.

### Manual refresh

```swift
await controller.refreshAll()
try await controller.refreshIntegration(id: integrationID)
```

`refreshAll()` refreshes registered adapters independently in parallel, catches each adapter failure, emits that failure as a redacted `.diagnostic` event and therefore does not throw. One slow or failing integration does not wait for or cancel another integration's refresh. `refreshIntegration(id:)` refreshes one registered adapter and rethrows `HomeCoreError.notConfigured` or the adapter failure. Both participate in `LoadingState.refreshingIntegrationIDs`; overlapping refreshes of the same integration keep that ID loading until the last refresh finishes. Neither call proves realtime delivery or individual device reachability.

---

## 2. Integration configuration and restoration

Canonical first-party integration instance IDs are:

| Kind | Canonical ID |
|---|---|
| Tapo | `tapo.main` |
| Hive | `hive.main` |
| Ring | `ring.main` |

`IntegrationAdapterFactory.canonicalInstanceID(for:)` is the authoritative helper.

### Configure a new integration

```swift
let adapter = try await controller.configureIntegration(.hive)
```

`configureIntegration(_:displayName:config:)`:

1. creates the canonical `IntegrationInstance`;
2. constructs the matching adapter;
3. persists the instance in SQLite;
4. registers it with `HomeController` for device/health event observation;
5. returns the adapter so the UI can authenticate it.

It does **not** complete login or guarantee that discovery has succeeded. Call authentication first when needed, then `try await adapter.start()`.

Passing `config` replaces the persisted adapter configuration for that canonical integration. Do not put secrets in `config`; adapter configuration is SQLite, not a secret store.

### Restoration after launch

`controller.start()` loads persisted integration instances and recreates supported adapters automatically. Use these snapshot methods for settings/onboarding state:

```swift
let integrations = await controller.integrations()
let integration = await controller.integration(id: IntegrationAdapterFactory.canonicalInstanceID(for: .ring))
let adapter = await controller.adapter(id: IntegrationAdapterFactory.canonicalInstanceID(for: .ring))
```

`adapter(id:)` is needed for reauthentication and documented adapter-specific helpers. Do not use it for normal device commands; use `HomeController.execute`.

### Sign-out and removal

```swift
try await controller.signOutIntegration(id: integrationID)
try await controller.removeIntegration(id: integrationID, signOutFirst: true)
```

`signOutIntegration(id:)` deletes that integration's persisted credentials through its adapter, marks the integration `notConfigured`, keeps the canonical instance/adapter available for reauthentication, and does not remove the device cache. Exact adapter behaviour:

- Tapo: deletes the stored cloud username/password locally;
- Hive: best-effort remote `ForgetDevice` for the remembered device, then deletes the local session even if remote forget fails;
- Ring: deletes the local hardware-ID/token session; there is no remote session revocation helper in the current reverse-engineered baseline.

`removeIntegration(id:signOutFirst:)` is destructive local removal. With the default `signOutFirst: true` it attempts sign-out first, but a remote sign-out failure does not block local removal; the failure is emitted as a redacted `.diagnostic` event. It unregisters the adapter and deletes the integration plus its cached/persisted devices. Require explicit UI confirmation before calling it.

---

## 3. Interactive authentication flow

All three first-party adapters implement `InteractiveAuthenticatingAdapter`:

```swift
guard let auth = adapter as? any InteractiveAuthenticatingAdapter else { return }
var continuation = try await auth.beginAuthentication(
    .usernamePassword(username: username, password: password)
)

while true {
    switch continuation {
    case .authenticated:
        try await adapter.start()
        return
    case .needsOneTimeCode(let prompt):
        let code = collectCodeFromUser(prompt)
        continuation = try await auth.continueAuthentication(.oneTimeCode(code))
    case .needsPassword(let prompt):
        showNonSecretConfigurationPrompt(prompt)
        return
    case .failed(let message):
        showAuthenticationError(message)
        return
    }
}
```

The exact continuation flow is adapter-dependent. Do not hard-code that 2FA always or never appears.

Ring also supports refresh-token onboarding:

```swift
let continuation = try await auth.beginAuthentication(.refreshToken(token))
```

Treat refresh tokens as secrets. Collect them in a secure text entry; never write them to files, SQLite, logs or analytics.

`cancelAuthentication()` abandons a pending interactive flow.

Credential rules:

- usernames may be non-secret UI state;
- passwords, one-time codes, refresh/access tokens, hardware/session secrets and Hive remembered-device secrets are secrets;
- persisted secrets belong behind `CredentialStore`/Keychain only;
- HomeCore health/error text is redacted defensively, but the UI must still avoid logging it as a diagnostic channel for secrets. Facade-persisted diagnostic/command error payloads pass through shared key/value, bearer/authorization/cookie, email, JWT and long-token redaction before storage.

---

## 4. Homes, rooms and device snapshots

Snapshot reads are synchronous value returns on the `HomeController` actor and therefore use `await` from UI code:

```swift
let homes = await controller.homes()
let rooms = await controller.rooms()
let devices = await controller.devices()
let roomDevices = await controller.devices(in: room.id)
let device = await controller.device(id: deviceID)
let health = await controller.adapterHealth()
let events = await controller.recentEvents(limit: 100)
```

Room operations currently available:

```swift
let room = try await controller.createRoom(name: "Kitchen", sortOrder: 0)
let renamed = try await controller.renameRoom(id: room.id, to: "Utility")
try await controller.assignDevice(device.id, to: room.id)
try await controller.assignDevice(device.id, to: nil) // unassign
try await controller.deleteRoom(id: room.id)
```

Room names are trimmed and cannot be empty. Deleting a room does not delete devices; it atomically unassigns them from that room. Multiple-home management is not implemented.

Device room assignment is local HOMEos state. `HomeController` preserves it when adapters refresh full device state.

### Favourites are app-local (contract gap)

HomeCore has no favourite-device model and no synchronization contract. The owner-mandated Favourites section is therefore implemented as app-local state in the first shell milestone: `HomeStore` in the `HomeAppCore` package persists favourite device IDs through `UserDefaultsDeviceFavouritesStore` (UserDefaults key `homeos.favouriteDeviceIDs`). Consequences the UI must keep honest:

- favourites are stored only in this app on this iPad; they do not sync to other devices, other installs or the backend;
- only opaque device IDs are stored — never credentials or sensitive household data;
- stale favourite IDs left behind by removed devices are tolerated and filtered out of presentation rather than treated as backend truth.

If a durable cross-device favourite model is ever required, it must be added to HomeCore deliberately rather than improvised in app state.

---

## 5. Event streaming model

Use `eventStream()` for live invalidation and activity events:

```swift
let stream = await controller.eventStream()
let initialDevices = await controller.devices()

Task {
    for await event in stream {
        // Re-read the affected snapshot or the full device list.
    }
}
```

Subscribe before reading the initial snapshot to avoid missing an update between the two calls. The stream is live-only; use `recentEvents(limit:)` for the durable activity feed. Subscriber buffering is bounded for the 2 GB target: facade events retain the newest buffer (500 events by default), adapter events retain the newest 100, and adapter health retains only the latest value. A consumer that falls behind can miss intermediate live events, so always re-read snapshots/health rather than trying to reconstruct state event-by-event. Persisted activity history is also bounded: event inserts retain at most the newest 1,000 events and delete events older than seven days; command-result inserts retain at most 500 results and delete results older than 30 days. These bounds are deletion caps, not a promise that any particular event remains available.

Important `HomeEventKind` values for the UI:

| Kind | Meaning |
|---|---|
| `.deviceUpdated` | Live-only invalidation: the adapter device first appeared or was rediscovered, or its metadata/capabilities/room assignment changed. Re-read the device snapshot. |
| `.deviceRemoved` | Device removed because its integration was removed; not emitted for lossy rediscovery. |
| `.deviceStateChanged` | Live-only invalidation: device state changed. Re-read the device snapshot. |
| `.adapterHealthChanged` | Integration health changed. |
| `.integrationAdded` / `.integrationUpdated` / `.integrationRemoved` | Canonical integration lifecycle changed. |
| `.roomAdded` / `.roomUpdated` / `.roomRemoved` | Room lifecycle changed. |
| `.loadingStateChanged` | Live-only backend refresh/command loading transition. |
| `.commandAccepted` | Command passed facade validation and started adapter execution. |
| `.commandCompleted` | Command completed through the facade. |
| `.commandFailed` | Command failed or was rejected. |
| `.ringMotion` | Ring motion appeared in cloud history; polling-delayed, not realtime. |
| `.ringDing` | Ring doorbell ding appeared in cloud history; polling-delayed, not realtime. |
| `.aiConfirmationRequested` / `.aiConfirmationApproved` / `.aiConfirmationRejected` / `.aiConfirmationExpired` | AI confirmation lifecycle changed. Payload includes `ai.confirmationID`, `ai.commandCount` and expiry time. |
| `.diagnostic` | Redacted diagnostic/user-actionable backend note. |

`.loadingStateChanged`, `.deviceUpdated` and `.deviceStateChanged` are live-only UI invalidations and are not durable activity history. The durable activity feed intentionally excludes ephemeral loading transitions and high-frequency device state churn; current state belongs in the device snapshot. All other event kinds remain durable activity events.

`AdapterEvent.devicesChanged` is a full adapter snapshot, but discovery can be lossy (especially Tapo UDP). `HomeController` upserts the received devices and preserves missing cached/persisted devices rather than deleting user assignments on transient discovery failure. A missing device is marked stale/unreachable and emits a live-only `.deviceStateChanged`; explicit device removal is not implemented yet. Device rows are persisted only when their semantic content changes or when they are new; timestamp-only refresh noise updates the in-memory snapshot without a SQLite write.

---

## 6. Loading state

Read the current backend work snapshot with:

```swift
let loading = await controller.loadingState()
```

`LoadingState` contains:

- `refreshingIntegrationIDs: Set<IntegrationID>` — integrations currently inside facade-triggered refresh;
- `executingDeviceIDs: Set<DeviceID>` — devices currently inside facade command execution;
- `isBusy: Bool` — true when either set is non-empty.

`.loadingStateChanged` events announce transitions. Payload values are strings/bools because `HomeEvent.payload` uses `StateValue`:

- `isBusy`;
- comma-separated `refreshingIntegrationIDs`;
- comma-separated `executingDeviceIDs`.

Use this for spinners/disable states. Authentication and configuration calls are direct `async` calls, so their local button/page loading state belongs to the UI rather than this backend snapshot.

---

## 7. Devices, capabilities and state

A `Device` is a value type with stable identity:

- `id`: canonical HomeCore ID, normally `<integration-id>:<native-id>`;
- `integrationID` and `nativeID`;
- optional `roomID`;
- display/model/firmware metadata;
- `capabilities: [Capability]`;
- `state: DeviceState`;
- `connectivity`;
- integration-specific `metadata`.

Always drive available controls from `capabilities`, never from device name/model guesses. Check `device.validate(command)` indirectly by calling `HomeController.execute`; validation errors are typed as `CommandValidationError`.

### Capability and command mapping

| Capability | Commands | Main state keys |
|---|---|---|
| `.power` | `.setPower(Bool)` | `.power` |
| `.brightness` | `.setBrightness(percent:)` | `.brightnessPercent` |
| `.colorHSV` | `.setColorHSV(hue:saturation:brightness:)` | `.hueDegrees`, `.saturationPercent` |
| `.colorTemperature` | `.setColorTemperature(kelvin:brightness:)` | `.colorTemperatureKelvin` |
| `.lightEffect` | `.setLightEffect(effectID:)`, `.clearLightEffect` | `.lightEffectID` |
| `.thermostat` | `.setThermostatSetpoint(celsius:)`, `.setThermostatMode(_:)` | `.temperatureCelsius`, `.targetTemperatureCelsius`, `.thermostatMode`, `.heatingAction` |
| `.heatingBoost` | `.startHeatingBoost(minutes:targetCelsius:)`, `.stopHeatingBoost` | `.boostRemainingMinutes` |
| `.heatOnDemand` | `.setHeatOnDemand(Bool)` | `.heatOnDemandEnabled` |
| `.hotWater` | `.setHotWaterMode(_:)`, `.startHotWaterBoost(minutes:)`, `.stopHotWaterBoost` | `.hotWaterMode`, `.boostRemainingMinutes` |
| `.camera` | no generic stream/snapshot command yet | none; snapshot/live-stream/recording capability flags only |
| `.motionSensor` | read-only | `.motionDetected` |
| `.temperatureSensor` | read-only | `.temperatureCelsius` |
| `.humiditySensor` | read-only | `.humidityPercent` |
| `.motionEvents` | read-only/event capability | event stream/history, not necessarily current state |
| `.dingEvents` | read-only/event capability | event stream/history |
| `.battery` | read-only | `.batteryPercent`, `.batteryLow` |
| `.connectivity` | read-only | `.online`, `.signalStrength` |
| `.energyMetering` | read-only | `.energyWatts`, `.todayEnergyKWh`, `.monthEnergyKWh` |
| `.contactSensor` | read-only | `.contactOpen` |
| `.cameraLight` | `.setCameraLight(Bool)` | `.cameraLightOn` |
| `.siren` | `.setSiren(Bool)` | `.sirenActive` |
| `.deviceSchedule` | no `DeviceCommand`; rules are managed through `DeviceAutomationControllingAdapter` | none; rules are read on demand, not polled state |
| `.countdownTimer` | no `DeviceCommand`; managed through `DeviceAutomationControllingAdapter` | none |
| `.awayMode` | no `DeviceCommand`; managed through `DeviceAutomationControllingAdapter` | none |

`DeviceState` also carries `updatedAt`, `isReachable`, `isStale` and optional `source`. Show staleness honestly; cloud polling is not realtime.

### Command execution

```swift
let result = try await controller.execute(.setBrightness(percent: 60), on: device.id)
```

`CommandResult` includes status, whether a verification refresh was performed, an optional message and completion time.

The facade validates capability support and value ranges before routing to the owning adapter. Adapter implementations may apply stricter ecosystem constraints.

Sensitive commands are:

- thermostat setpoint/mode;
- heating boost start/stop;
- Heat on Demand enable/disable;
- hot-water mode/boost start/stop;
- siren on/off.

The UI must present an explicit confirmation for these. There is no backend `--yes` flag; confirmation is a UI responsibility.

### Hive light caveat

Hive cannot atomically apply colour temperature and brightness in the pinned upstream command path. `HiveAdapter` rejects `.setColorTemperature(kelvin:brightness:)` when brightness is non-nil instead of silently dropping it. Send colour temperature and brightness as separate commands.

---

## 8. AI assistant command flow

The implemented AI backend is a one-shot command planner plus deterministic validation/confirmation pipeline. It does not keep conversational memory and does not execute model output blindly.

### Construction and credentials

Provider API keys are secrets. Store them through the narrow controller boundary, which writes only to `CredentialStore`/Keychain and never exposes key bytes in its configuration snapshot:

```swift
try await controller.updateAIProviderSettings(AIProviderSettings(
    providerKind: .openAICompatible,
    openAIModel: nil,       // nil uses the documented default
    openAIEndpoint: nil,    // nil uses the official HTTPS endpoint
    anthropicModel: nil
))
try await controller.setAIProviderAPIKey(userEnteredKey, for: .openAICompatible)
let ai = try await controller.makeConfiguredAIAssistantService()
```

`controller.aiProviderConfiguration()` returns only non-secret settings plus `hasOpenAIAPIKey`/`hasAnthropicAPIKey` occupancy booleans for UI presentation. It never returns the keys themselves.

Implemented providers:

- `OpenAICompatibleAIProvider(endpoint:model:apiKey:httpClient:)`, defaulting to `https://api.openai.com/v1/chat/completions` and using the JSON-object chat-completions shape; custom endpoints must use HTTPS, and endpoints supplied through user settings must additionally be complete URLs with a host and no embedded credentials or fragment;
- `AnthropicAIProvider(endpoint:model:apiKey:maxTokens:httpClient:)`, defaulting to `https://api.anthropic.com/v1/messages` with `anthropic-version: 2023-06-01`; the type's custom endpoints must use HTTPS, although the user settings surface currently exposes a custom endpoint only for the OpenAI-compatible provider.

Treat endpoint text as security-sensitive user configuration: the configured OpenAI-compatible key is sent as a bearer credential to that HTTPS endpoint, so the UI must never silently import or auto-apply endpoint values from untrusted sources. Endpoint settings are ordinary plaintext configuration rather than secret storage; the backend rejects embedded usernames/passwords so credentials cannot be copied into SQLite through the endpoint field.

Useful non-secret setting keys are `AISettingsKeys.provider`, `.openAIModel`, `.openAIEndpoint` and `.anthropicModel`; ordinary app code should update them through `HomeController.updateAIProviderSettings` rather than writing persistence directly. API keys use `AICredentialKeys.openAIAPIKey` or `.anthropicAPIKey` behind `HomeController.setAIProviderAPIKey`, never SQLite/settings.

### Proposals

```swift
let outcome = try await ai.propose(prompt: "turn off the office plug")
switch outcome {
case .executed(let summary, let results):
    showCompleted(summary, results)
case .confirmationRequired(let confirmation):
    showConfirmation(confirmation)
}
```

The backend sends the provider a redacted snapshot containing home/room/device names, opaque per-request device references, integration kinds, capability constraints, state values, connectivity/staleness and adapter-health states. It does not send canonical device IDs, native IDs/serials, integration metadata, credential-store keys, tokens, usernames, passwords or local network addresses. Provider output must reference only those opaque references; unknown references are rejected.

The deterministic pipeline then:

1. parses the concise command JSON into canonical `DeviceCommand` values;
2. rejects malformed/unsupported command types and unknown device references;
3. validates every command against the current device capability constraints before any execution;
4. executes a single normal-sensitivity command immediately;
5. requires confirmation for any sensitive command or any proposal affecting more than one device command;
6. rejects proposals over the service maximum of 10 commands.

If the model returns no commands, the outcome is `.executed(summary, results: [])`; treat that as an informational/no-op answer.

### Confirmations

`AIPendingConfirmation` is durable and contains:

- `id`, `createdAt`, `expiresAt` and `status`;
- user-facing `summary`;
- exact canonical `commands` (`AIAction` values with device ID/name, room name and `DeviceCommand`).

Default expiry is five minutes after creation. Render the exact command list, not just the model summary. Approval executes the stored canonical commands, revalidated against the devices current at approval time:

```swift
let pending = try await ai.pendingConfirmations()
let results = try await ai.approve(id: confirmation.id)
try await ai.reject(id: confirmation.id)
```

Approval executes commands sequentially. If validation or execution fails part-way through, the error is thrown after any earlier commands have already run; command events/results are the audit trail. An approved confirmation remains approved even if execution later fails. Rejected/expired confirmations cannot be approved. Expiry is applied lazily when pending/confirmation/approval APIs are called.

Confirmation lifecycle events are `.aiConfirmationRequested`, `.aiConfirmationApproved`, `.aiConfirmationRejected` and `.aiConfirmationExpired`. Payload keys are `ai.confirmationID`, `ai.commandCount` and `ai.expiresAt` as a Unix timestamp.

AI loading is UI-local because `propose`/`approve` are direct async calls; these operations are not included in `LoadingState.executingDeviceIDs` until their stored commands reach `HomeController.execute`.

---

## 9. Adapter health semantics

Read health snapshots with `adapterHealth()` and update from `.adapterHealthChanged` events. Repeated reports with the same state, message, retry-at presence and affected-capability set only refresh the snapshot timestamps/retry estimate; they do not emit duplicate activity events, so use a local timer if a countdown or “last checked” label needs second-by-second freshness.

States:

| State | UI meaning |
|---|---|
| `.notConfigured` | No usable credential/configuration yet. |
| `.authenticating` | Login/token/session validation in progress. |
| `.needsAuthentication` | User action is required. Service-detected credential expiry suspends adapter polling until successful reauthentication; an interactive sign-in prompt/failure does not by itself stop an existing working session. |
| `.ready` | Adapter is operating normally. |
| `.degraded` | Some capabilities are unavailable or polling/push is degraded. |
| `.offline` | Adapter/service/device path is currently unreachable; cached state may remain. |
| `.unsupported` | Requested integration/feature is not supported. |

Health may include a redacted message, retry time and affected capabilities. Do not treat `.ready` as proof that every device is online; inspect each device's connectivity/state too.

---

## 10. Ecosystem-specific behavior the UI must expose honestly

### Tapo

- Direct local LAN control; no cloud service is used by the adapter.
- UDP discovery and local-network permission are required on iOS.
- Login validates the TP-Link/Tapo account against discovered local devices. A login attempt on a LAN with no compatible discovered device can fail even if the account credentials are correct.
- A failed first login with no previously stored credentials reports `.needsAuthentication`. If a working session or stored credentials already exist, a failed replacement login reports `.degraded` and any existing polling session continues.
- Implemented first scope is SMART plugs/bulbs/switches plus evidenced hub/power-strip children: power for child plugs/switches, temperature/humidity/contact/motion sensor state, battery state, and TRV target-temperature control. Parent hubs and power-strip parents do **not** expose aggregate power unless their own `device_on` field is present. Child writes are wrapped in upstream-compatible `control_child` envelopes; child connectivity comes from the parent-reported `status` field and offline children reject writes before network I/O.
- While a dynamic light effect is active, brightness state comes from that effect's first `color_status_list` entry; brightness writes edit the active rule with `edit_dynamic_light_effect_rule`. Activating an effect first copies the current brightness into the target rule, then enables it.
- Tapo TRVs expose `.heat`/`.off` thermostat modes, matching the heat/off HVAC mode mapping used by Home Assistant for the upstream frost-protection switch: `.off` writes `frost_protection_on=true`, `.heat` writes it false, and setpoint writes also clear frost protection. `.heatingAction` remains the separate operating-state projection (`heating`, `idle`, `off` or `unknown`). No schedule mode is exposed because the periodic child state does not identify whether a smart-control schedule is active. Temperature-unit conversion occurs at the adapter boundary; canonical state is Celsius.
- Tapo sensor state is foreground poll-derived state, not realtime trigger history. Water-leak/button and other unmodelled child categories may appear only with evidenced connectivity/battery state until accurate capabilities exist. Child energy metering and advanced child light effects are not currently exposed.
- Polling is foreground-only. If broadcast rediscovery finds no endpoints, startup falls back to direct refresh of already known devices before reporting offline. Rejected credentials surface as `.needsAuthentication`; unsupported-only discovery surfaces as `.unsupported`, not a transient retry. IP changes/device churn need live validation.

#### Tapo device-local automation

Schedule, countdown-timer and away-mode rules are adapter-specific value APIs, not generic capabilities beyond their marker presence and not `DeviceCommand`s — mirroring the Hive weekly schedule boundary. The `.deviceSchedule`, `.countdownTimer` and `.awayMode` capabilities are marker capabilities emitted when the device reports the matching SMART components; they exist so presentation can be capability-generated. The rule lists themselves are read on demand (for example when a detail surface opens), never as part of polling device state.

Cast the configured adapter to the public protocol:

```swift
if let automation = adapter as? any DeviceAutomationControllingAdapter {
    let snapshot = try await automation.automationSnapshot(deviceID: device.id)
    let added = try await automation.addScheduleRule(rule, deviceID: device.id)
    try await automation.editScheduleRule(edited, deviceID: device.id)
    try await automation.removeScheduleRules(ids: [id], deviceID: device.id)
    let timer = try await automation.replaceCountdownTimer(delaySeconds: 1800, desiredStates: ["on": .bool(false)], deviceID: device.id)
    try await automation.removeCountdownTimers(ids: [timerID], deviceID: device.id)
}
```

`DeviceAutomationSnapshot` carries optional schedule/countdown/away-mode sections matching the device's reported components. Semantics the UI must honour:

- Times are device-local wall-clock times or sunrise/sunset offsets within ±360 minutes; the device evaluates them in its own configured timezone. Do not convert timezones.
- Schedule rules are one-shot (nil `repeatDays`) or weekly repeats. `desiredStates` usually carries `on` for plugs; bulbs/strips may additionally carry brightness/colour fields written by the vendor app. Edits must preserve unknown desired-state keys and unknown firmware fields rather than normalising them away; the model types round-trip them deliberately.
- Rule ids are device-assigned; edits require the read id. Do not invent ids client-side.
- Devices generally allow at most one armed countdown timer (24-hour maximum). Replacing a timer is remove-all-then-add; present replacement honestly when one is already armed.
- Writes are not proof of state. Re-read the snapshot after a write and treat the reloaded snapshot as the confirmation.
- Away-mode write payloads are inferred from the observed read shape and labelled fixture-only in `docs/progress.md`; they are implemented but not yet live-verified.
- Operations reject devices that do not report the component, unknown devices and devices waiting for rediscovery. Hub children are routed through `control_child` transparently.

### Hive

- Cloud polling only; no realtime push.
- Normal effective polling cadence is about 120 seconds, with immediate verification refresh after writes.
- Interactive Cognito login may require SMS 2FA and remembered-device registration.
- Canonical internal temperature is Celsius. Fahrenheit account conversion occurs at the adapter boundary.
- Current implementation covers mapped heating/TRV control, hot water, active plugs, supported lights, contact sensors and motion sensors.
- Weekly heating/TRV and hot-water schedule read/replace plus account-level holiday mode are implemented through the adapter-specific helpers below. Heat on Demand is exposed as `.heatOnDemand` only on heating products that report `props.autoBoost`; writes send `autoBoost` as `ENABLED`/`DISABLED`, matching pyhive/Home Assistant. The `.heatOnDemandEnabled` state reads the feature setting echoed in `state.autoBoost`; `props.autoBoost.active` only means a heat-on-demand boost is firing right now (the owner's live thermostat reports the feature ENABLED while `active` is false whenever idle) and is used only as a fallback when a product does not echo the setting. TRV `autoBoost` fields are inputs to that zone-level feature, not separate TRV controls. Sense safety events, alarm/siren panel semantics and Hive actions are not implemented.


#### Hive weekly schedules

Weekly schedules are adapter-specific value APIs, not generic capabilities and not `DeviceCommand`s. Cast the configured adapter to the public protocol:

```swift
if let hive = adapter as? any HiveSchedulingAdapter {
    // Explicit destructive-schedule surfaces use this forced whole-home read
    // rather than a recently coalesced poll snapshot. Ordinary polling/manual
    // adapter refresh keeps its existing coalescing behaviour.
    let refreshedDevices = try await hive.refreshScheduleData()
    let currentDevice = refreshedDevices.first { $0.id == device.id } ?? device

    let heating = try await hive.heatingSchedule(deviceID: currentDevice.id)
    let heatingDeviceAfterWrite = try await hive.replaceHeatingSchedule(
        deviceID: currentDevice.id,
        with: editedHeating
    )

    let hotWater = try await hive.hotWaterSchedule(deviceID: currentDevice.id)
    let hotWaterDeviceAfterWrite = try await hive.replaceHotWaterSchedule(
        deviceID: currentDevice.id,
        with: editedHotWater
    )
    // Use the returned after-write snapshots, rather than the pre-edit device,
    // for any mode/range context shown after a successful replacement.
}
```

`HiveWeeklySchedule` contains `kind`, `timeZoneIdentifier` and exactly seven arrays named `monday` through `sunday`. Every day must be non-empty. Each `HiveScheduleSlot` has a local-time `startMinute` in `0..<1440`; duplicate start minutes are invalid. Heating slot values are `.heating(targetCelsius:)`; hot-water values are `.hotWater(isOn:)`. Initialisation/decoding sorts slots and rejects malformed values. Heating writes also enforce the device's thermostat minimum/maximum Celsius range.

Important semantics:

- `timeZoneIdentifier` comes from the Hive account payload when available. Hive minute offsets are local schedule times; HomeCore does not convert them to UTC or perform DST arithmetic.
- Canonical values are Celsius even for a Fahrenheit-labelled Hive account; conversion happens only at the adapter wire boundary.
- Replacement is whole-week only. There is no partial day/slot patch API. It is also not a merge or compare-and-swap: changes made elsewhere after the last confirmed load are overwritten if the reviewed replacement succeeds, so destructive confirmation must state that consequence honestly.
- `refreshScheduleData()` is the explicit schedule-surface refresh escape hatch: it forces a whole-home network read and returns the refreshed device snapshots so current mode/range context does not depend on poll timing. It does not change ordinary `refreshAll()` coalescing semantics.
- Before writing, the adapter performs its own forced whole-home refresh so product type, online state and heating range validation use current context. It then sends the nested weekly JSON Hive expects, performs another immediate forced whole-home refresh, and compares the stored normalized week exactly. If Hive accepts the write but does not store it, the call throws instead of claiming success. On success the replacement methods return the device snapshot observed by that post-write verification refresh, so UI mode/range context is not reused from a stale pre-edit snapshot.
- Require explicit user confirmation before replacing either schedule. These are sensitive household-behaviour changes even though they are outside the generic sensitive-command model.
- Empty/missing upstream schedule objects are reported as unsupported/malformed rather than inventing a week.
- A pyhive-style now/next/later derivation is available as pure backend model logic:

```swift
if let progression = heating.nowNextLater() {
    progression.now    // active slot, including exact start-minute boundaries
    progression.next   // next future slot
    progression.later  // the slot after next
}
```

  Each `HiveScheduleOccurrence` contains the weekday, original slot, absolute `startsAt` and `endsAt`. The week is interpreted in `timeZoneIdentifier` (falling back to the device timezone only if that identifier is invalid); `Date` values remain absolute instants for UI formatting. A slot starting exactly at the current minute is already `now`. `nowNextLater(at:)` returns `nil` only if calendar construction fails for an otherwise validated week; treat nil as unavailable rather than inventing a slot. DST/clock-change behaviour follows `Calendar` in the account timezone and needs real-device validation. Occurrences are generated directly around the query instant, so a slot rolled across a clock change cannot become active before it starts. If a nonexistent spring-forward minute resolves onto a real later slot, the exact real slot wins and the zero-length duplicate is omitted; a nonexistent minute without a real collision keeps Calendar's forward-shifted instant. Autumn repeated minutes use Calendar's first occurrence. The derivation is pure schedule arithmetic: it does not imply the product is currently in schedule mode, so the UI must still inspect the thermostat/hot-water mode and the device's online/reachable state before presenting it as active behaviour.

For file interchange and `homecore-cli schedule hive ... --set-file`, use the JSON emitted by `homecore-cli schedule hive ... --json`. It is the `Codable` form of `HiveWeeklySchedule`; slot values use keys such as:

```json
{"startMinute":300,"value":{"heating":{"targetCelsius":21.5}}}
{"startMinute":960,"value":{"hotWater":{"isOn":true}}}
```

All seven lowercase weekday arrays must be present in that JSON. The CLI requires `--yes` for replacement.

#### Hive holiday mode

Holiday mode is adapter-specific **account/home-level** state, not a device capability and not a `DeviceCommand`. Do not attach it to a thermostat card as though it were per-device state. Cast the configured adapter to the public protocol:

```swift
if let hive = adapter as? any HiveHolidayModeAdapter {
    let current = try await hive.holidayMode()
    try await hive.scheduleHolidayMode(startsAt: start, endsAt: end, temperatureCelsius: 12)
    try await hive.cancelHolidayMode()
}
```

`POST` replaces any existing holiday window; there is no patch operation. `scheduleHolidayMode` therefore means schedule/replace. Cancellation affects the whole home. Require explicit user confirmation before either write even though these calls are outside the generic sensitive-command model.

Truthful state semantics:

- `HiveHolidayMode.enabled` and `.active` are retained separately because Hive reports both. The derived `status` is `.active` when `active` is true, `.scheduled` when it is enabled but not yet active, and `.off` when neither flag is true.
- Disabled or otherwise partial Hive responses can retain, omit or null out window/temperature fields. Optional values remain optional; the backend does not invent dates or temperatures, and a completely empty state or missing `enabled`/`active` booleans is malformed rather than reported as safely off.
- `startsAt` and `endsAt` are absolute-instant `Date` values decoded from epoch milliseconds. They are not minute offsets and are not converted through the account timezone.
- Scheduling validates that the end is after the start and validates the temperature against Hive's physical 5–32 °C heating range. Upstream live evidence indicates Hive accepts a start already in the past even though its own app UI disallows that, so HomeCore does not invent an additional start-must-be-future requirement; its core window invariant is end-after-start.
- Internal values are canonical Celsius. Fahrenheit-labelled accounts convert only at the adapter wire boundary, matching thermostat/schedule handling. If holiday mode is read/scheduled before normal discovery has populated the account unit, the adapter performs a whole-home fetch first rather than silently assuming Celsius.
- Writes use the same Cognito freshness/unauthorized re-authentication/retry semantics as other Hive writes. After an accepted write the adapter forces a whole-home refresh and then verifies the authoritative holiday endpoint; scheduling compares the stored window/temperature and cancellation requires both booleans false. A verification mismatch or failure throws instead of claiming success.
- Empty or near-empty write response bodies such as `{}` are tolerated because the endpoint is verified afterwards. Read responses still must contain truthful state.
- Hive remains delayed cloud polling, not realtime. A successful write can change heating behaviour immediately at the cloud, but ordinary device-state presentation still has the normal polling/staleness constraints.

`homecore-cli holiday hive [--json]` is a read-only inspection command. Holiday writes are deliberately not exposed through the CLI in this milestone; if a write command is added later it must use the same explicit `--yes` gate as other sensitive writes.

### Ring

- Native reverse-engineered cloud baseline only.
- Password/2FA or refresh-token login stores a hardware-ID/token session in Keychain; passwords are not persisted.
- Device/event polling is normally one minute. Ring motion/ding events are delayed cloud-history events, not realtime push.
- Realtime push and WebRTC live view are unavailable under the no-server/no-bridge constraint. Do not show a live-view control as available.
- Camera light and siren are exposed only when payload evidence supports them. Siren is sensitive.
- Snapshot/recording availability depends on connectivity, subscription, Ring Edge/end-to-end-encryption and Ring service behavior.

Ring-specific public helpers may be called after casting the configured adapter:

```swift
if let ring = adapter as? RingAdapter {
    let history = try await ring.eventHistory(deviceID: device.id, limit: 10)
    let jpegData = try await ring.snapshot(deviceID: device.id)
    let url = try await ring.recordingURL(deviceID: device.id, dingID: dingID)
}
```

These are adapter-specific helpers, not generic capabilities. They throw when the device is unknown/offline, credentials expire, the subscription/encryption state does not permit media, or Ring rejects the request.

---

## 11. Errors and user-facing presentation

Public errors are typed but still need UI copy. Important categories:

- `HomeCoreError.notConfigured` — integration/adapter missing or incomplete;
- `HomeCoreError.authenticationRequired` / `.authenticationFailed` — user reauthentication path;
- `HomeCoreError.deviceUnavailable` — unknown/offline device;
- `HomeCoreError.unsupported` — unsupported integration/feature;
- `CommandValidationError.unsupportedCapability` — device does not expose the capability;
- `CommandValidationError.invalidValue` — value outside capability/ecosystem constraints;
- `HiveScheduleValidationError` — incomplete/malformed weekly schedule input or a heating/hot-water kind mismatch;
- `HiveHolidayModeValidationError` — inverted, non-finite or unrepresentable holiday window values or a temperature outside Hive's physical heating range;
- `AICommandParseError` — malformed/unsupported provider command JSON;
- `AIProviderError` — provider HTTP/schema failure;
- `HomeCoreError.commandRejected` — expired/rejected confirmation, excessive/unknown AI command proposal or empty prompt;
- ecosystem-specific errors such as `RingError` may escape adapter-specific helper calls.

Messages are intended to be redacted, but UI should present concise copy rather than dumping underlying errors into banners. Preserve detailed text only in local diagnostics if needed.

---

## 12. Explicitly not available in this backend milestone

Do not design UI that depends on these yet:

- conversational/multi-step AI memory, tool-calling loops and on-device inference;
- multi-home management;
- Ring realtime push, WebRTC live view or guaranteed missed-event collection while suspended;
- background execution guarantees;
- live-account/live-device validation results for Hive and Ring beyond the narrow verified paths recorded in `docs/progress.md`.

These are product gaps, not hidden functionality.

---

## 13. UI implementation rules

1. Use `HomeController` for snapshots, rooms, commands, refresh and lifecycle.
2. Use adapter objects directly only for interactive authentication, the documented Hive schedule/holiday-mode helpers, the documented Ring media/history helpers and the documented Tapo device-local automation helpers.
3. Render controls from capabilities, never product-name guesses.
4. Require explicit confirmation for sensitive direct commands, Hive schedule replacement, Hive holiday-mode scheduling/cancellation and every AI confirmation; render exact stored AI commands before approval.
5. Show polling delay/staleness and degraded health honestly.
6. Never write secrets to UserDefaults, files, SQLite, logs, analytics or the repository.
7. Keep the UI value-type oriented and small enough for the iPad mini 4/A8/2 GB RAM target; avoid unbounded event/model copies in memory.
