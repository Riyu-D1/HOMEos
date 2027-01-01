import Foundation
import HomeCore

/// Semantic role of a detail section. The role is derived only from the
/// capability object and its writability/sensitivity, never from product names.
enum DeviceDetailControlRole: String, Equatable, Sendable {
    /// Normal writable control whose committed proposal does not require a
    /// sensitive-command confirmation.
    case writable
    /// Writable control whose command is backend-sensitive and must produce a
    /// confirmation-ready proposal before execution.
    case sensitive
    /// State-bearing capability with no control.
    case readOnly
    /// Capability/status explanation with neither a control nor a fabricated
    /// media surface.
    case informational
}

struct DeviceDetailSectionPlan: Identifiable, Equatable, Sendable {
    var capability: Capability
    var title: String
    var role: DeviceDetailControlRole

    var id: String { capability.kind.rawValue }
    var kind: CapabilityKind { capability.kind }
}

/// Broad category used only for accent selection. It remains capability-based:
/// presence of light/climate/security/plug capabilities selects the accent;
/// manufacturer, model and device-name strings are never inspected.
enum DeviceDetailCategory: Equatable, Sendable {
    case lights
    case climateHeating
    case securityCamera
    case plugs
    case neutral
}

enum DeviceDetailSectionPlanner {
    /// Stable owner-facing ordering: primary writable controls first, climate
    /// next, security controls/media, then read-only state. This ordering is a
    /// constant presentation choice, not a per-body sort of device data.
    static let sectionOrder: [CapabilityKind] = [
        .power,
        .brightness,
        .colorHSV,
        .colorTemperature,
        .lightEffect,
        .deviceSchedule,
        .countdownTimer,
        .awayMode,
        .thermostat,
        .heatingBoost,
        .heatOnDemand,
        .hotWater,
        .cameraLight,
        .siren,
        .camera,
        .motionSensor,
        .temperatureSensor,
        .humiditySensor,
        .contactSensor,
        .motionEvents,
        .dingEvents,
        .energyMetering,
        .battery,
        .connectivity
    ]

    static func plan(device: Device) -> [DeviceDetailSectionPlan] {
        var byKind: [CapabilityKind: Capability] = [:]
        for capability in device.capabilities where byKind[capability.kind] == nil {
            byKind[capability.kind] = capability
        }
        return sectionOrder.compactMap { kind in
            guard let capability = byKind[kind] else { return nil }
            return DeviceDetailSectionPlan(
                capability: capability,
                title: title(for: kind),
                role: role(for: capability)
            )
        }
    }

    static func title(for kind: CapabilityKind) -> String {
        switch kind {
        case .power: return "Power"
        case .brightness: return "Brightness"
        case .colorHSV: return "Colour"
        case .colorTemperature: return "Colour temperature"
        case .lightEffect: return "Light effect"
        case .thermostat: return "Heating"
        case .heatingBoost: return "Heating boost"
        case .heatOnDemand: return "Heat on Demand"
        case .hotWater: return "Hot water"
        case .camera: return "Camera"
        case .motionSensor: return "Motion"
        case .temperatureSensor: return "Temperature"
        case .humiditySensor: return "Humidity"
        case .motionEvents: return "Motion events"
        case .dingEvents: return "Doorbell events"
        case .battery: return "Battery"
        case .connectivity: return "Connectivity"
        case .energyMetering: return "Energy"
        case .contactSensor: return "Contact"
        case .cameraLight: return "Camera light"
        case .siren: return "Siren"
        case .deviceSchedule: return "Schedule"
        case .countdownTimer: return "Timer"
        case .awayMode: return "Away mode"
        }
    }

    static func role(for capability: Capability) -> DeviceDetailControlRole {
        switch capability {
        case .power(let power):
            return power.isWritable ? .writable : .readOnly
        case .brightness, .colorHSV, .colorTemperature, .lightEffect, .cameraLight,
             .deviceSchedule, .countdownTimer, .awayMode:
            return .writable
        case .thermostat, .heatingBoost, .heatOnDemand, .hotWater, .siren:
            return .sensitive
        case .camera:
            return .informational
        case .motionSensor, .temperatureSensor, .humiditySensor, .motionEvents, .dingEvents,
             .battery, .connectivity, .energyMetering, .contactSensor:
            return .readOnly
        }
    }

    /// Selects the section/category accent solely from capabilities.
    static func category(for device: Device) -> DeviceDetailCategory {
        let kinds = Set(device.capabilities.map(\.kind))
        if kinds.contains(.brightness) || kinds.contains(.colorHSV) || kinds.contains(.colorTemperature) || kinds.contains(.lightEffect) {
            return .lights
        }
        if kinds.contains(.thermostat) || kinds.contains(.heatingBoost) || kinds.contains(.heatOnDemand) || kinds.contains(.hotWater) {
            return .climateHeating
        }
        if kinds.contains(.camera) || kinds.contains(.motionSensor) || kinds.contains(.motionEvents) || kinds.contains(.dingEvents) || kinds.contains(.contactSensor) || kinds.contains(.cameraLight) || kinds.contains(.siren) {
            return .securityCamera
        }
        if kinds.contains(.power) {
            return .plugs
        }
        return .neutral
    }

    /// Capability-driven primary symbol. Lighting capabilities use the
    /// documented light-presence glyph; otherwise the first planned section's
    /// capability glyph is used. The fixed 32 pt rendering happens in the view.
    static func primarySymbolSpec(device: Device) -> SymbolSpec {
        let kinds = Set(device.capabilities.map(\.kind))
        if kinds.contains(.brightness) || kinds.contains(.colorHSV) || kinds.contains(.colorTemperature) || kinds.contains(.lightEffect) {
            return SymbolCatalog.lightPresence
        }
        guard let first = plan(device: device).first else {
            return SymbolCatalog.status.unknownFallback
        }
        return SymbolCatalog.spec(for: first.kind)
    }
}

/// Backend execution state supplied by the future shell/model layer. This
/// component does not derive optimism or execute commands itself.
struct DeviceDetailExecutionState: Equatable, Sendable {
    var isExecuting: Bool
    var pendingCommand: DeviceCommand?
    var pendingCopy: String?
    /// Concise, already-redacted user-facing failure copy supplied by the
    /// shell. Raw adapter errors must not be passed through here.
    var failureCopy: String?
    /// Capability whose command failed, so only that control rolls back while
    /// unrelated controls keep their confirmed values.
    var failureCapability: CapabilityKind?

    static let idle = DeviceDetailExecutionState(isExecuting: false)

    init(
        isExecuting: Bool,
        pendingCommand: DeviceCommand? = nil,
        pendingCopy: String? = nil,
        failureCopy: String? = nil,
        failureCapability: CapabilityKind? = nil
    ) {
        self.isExecuting = isExecuting
        self.pendingCommand = pendingCommand
        self.pendingCopy = pendingCopy
        self.failureCopy = failureCopy
        self.failureCapability = failureCapability
    }

    /// Progressive copy for one capability section, or nil when this execution
    /// belongs to another capability. The shell-provided copy wins when it is
    /// coherent; the canonical fallback is derived from the pending command.
    func pendingCopy(for capabilityKind: CapabilityKind) -> String? {
        guard isExecuting, let pendingCommand, pendingCommand.capabilityKind == capabilityKind else {
            return nil
        }
        if let pendingCopy, !pendingCopy.isEmpty { return pendingCopy }
        return DeviceDetailPresentation.pendingCopy(for: pendingCommand)
    }
}

/// A compact event input the shell can derive from durable `HomeEvent`
/// history. The detail component intentionally does not query adapters or the
/// controller for media/history.
struct DeviceDetailEvent: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case motion
        case ding
    }

    var id: String
    var kind: Kind
    var occurredAt: Date
    var summary: String?
}

struct DeviceAvailabilityPresentation: Equatable, Sendable {
    enum Level: String, Equatable, Sendable {
        case online
        case offline
        case degraded
        case stale
        case unknown
    }

    var level: Level
    var title: String
    var detail: String
    var symbolName: String
}

struct ReadOnlyValueRow: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var value: String
    var detail: String?
    var symbolName: String?
}

/// Typed extraction over `DeviceState` so presentation logic never treats a
/// missing value as a confirmed Off/false state.
enum DeviceStateReader {
    static func bool(_ device: Device, _ key: StateKey) -> Bool? {
        device.state[key]?.boolValue
    }

    static func int(_ device: Device, _ key: StateKey) -> Int? {
        device.state[key]?.intValue
    }

    static func double(_ device: Device, _ key: StateKey) -> Double? {
        device.state[key]?.doubleValue
    }

    static func string(_ device: Device, _ key: StateKey) -> String? {
        device.state[key]?.stringValue
    }

    static func thermostatMode(_ device: Device) -> ThermostatMode? {
        string(device, .thermostatMode).flatMap(ThermostatMode.init(rawValue:))
    }

    static func hotWaterMode(_ device: Device) -> HotWaterMode? {
        string(device, .hotWaterMode).flatMap(HotWaterMode.init(rawValue:))
    }

    static func heatingAction(_ device: Device) -> HeatingAction? {
        string(device, .heatingAction).flatMap(HeatingAction.init(rawValue:))
    }
}

/// Pure presentation/copy logic for honest state, units, staleness, events and
/// read-only capability rows.
enum DeviceDetailPresentation {

    // MARK: Time and availability

    /// Coarse relative age, intentionally inexpensive and deterministic. It is
    /// recalculated on appearance or meaningful state invalidation; controls do
    /// not own per-row timers.
    static func coarseAge(from updatedAt: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(updatedAt)))
        if seconds < 45 { return "just now" }
        if seconds < 90 { return "1 min ago" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = minutes / 60
        if hours < 24 { return hours == 1 ? "1 hr ago" : "\(hours) hr ago" }
        let days = hours / 24
        return days == 1 ? "1 day ago" : "\(days) days ago"
    }

    /// Context line for poll-derived state. Staleness is explicit and the copy
    /// never claims realtime delivery.
    static func updatedContext(device: Device, now: Date) -> String {
        let age = coarseAge(from: device.state.updatedAt, to: now)
        var context = age == "just now" ? "Checked just now" : "Last updated \(age)"
        if device.state.isStale {
            context += " · May be stale"
        }
        return context
    }

    static func availability(device: Device, now: Date) -> DeviceAvailabilityPresentation {
        let reportedOffline = DeviceStateReader.bool(device, .online) == false
        let offline = !device.state.isReachable || device.connectivity == .offline || reportedOffline
        let age = coarseAge(from: device.state.updatedAt, to: now)

        if offline {
            return DeviceAvailabilityPresentation(
                level: .offline,
                title: "Offline",
                detail: offlineDetail(device: device, age: age),
                symbolName: SymbolCatalog.status.connectivityOffline.activeName
            )
        }

        if device.connectivity == .degraded {
            let context = updatedContext(device: device, now: now)
            return DeviceAvailabilityPresentation(
                level: .degraded,
                title: "Connection degraded",
                detail: "Last known values remain shown. \(context).",
                symbolName: SymbolCatalog.status.connectivityDegraded.activeName
            )
        }

        if device.state.isStale {
            let context = updatedContext(device: device, now: now)
            return DeviceAvailabilityPresentation(
                level: .stale,
                title: "May be stale",
                detail: "\(context). Poll-derived state is not realtime.",
                symbolName: SymbolCatalog.status.staleHistoryDelayed.activeName
            )
        }

        if device.connectivity == .unknown {
            return DeviceAvailabilityPresentation(
                level: .unknown,
                title: "Availability unknown",
                detail: "\(updatedContext(device: device, now: now)).",
                symbolName: SymbolCatalog.status.unknownFallback.activeName
            )
        }

        return DeviceAvailabilityPresentation(
            level: .online,
            title: device.connectivity == .online ? "Online" : "Available",
            detail: "\(updatedContext(device: device, now: now)).",
            symbolName: SymbolCatalog.status.connectivityOnline.activeName
        )
    }

    private static func offlineDetail(device: Device, age: String) -> String {
        if let power = DeviceStateReader.bool(device, .power) {
            return "\(device.name) is offline. Last known \(power ? "On" : "Off"), updated \(age)."
        }
        return "\(device.name) is offline. Last updated \(age)."
    }

    /// Accessibility value for the detail-level pending cue. The exact word
    /// "pending" is intentional: assistive copy must never sound like a
    /// confirmed end state.
    static let pendingAccessibilityValue = "Pending, not yet confirmed"

    /// Pending copy never describes the requested end state as confirmed.
    static func pendingCopy(for command: DeviceCommand) -> String {
        switch command {
        case .setPower(let on): return TilePendingPresentation.pendingPowerLabel(turningOn: on)
        case .setBrightness: return "Setting brightness…"
        case .setColorHSV: return "Setting colour…"
        case .setColorTemperature: return "Setting colour temperature…"
        case .setLightEffect: return "Setting light effect…"
        case .clearLightEffect: return "Clearing light effect…"
        case .setThermostatSetpoint: return "Changing heating target…"
        case .setThermostatMode: return "Changing heating mode…"
        case .startHeatingBoost: return "Starting heating boost…"
        case .stopHeatingBoost: return "Stopping heating boost…"
        case .setHeatOnDemand(let enabled): return enabled ? "Turning on Heat on Demand…" : "Turning off Heat on Demand…"
        case .setHotWaterMode: return "Changing hot water mode…"
        case .startHotWaterBoost: return "Starting hot-water boost…"
        case .stopHotWaterBoost: return "Stopping hot-water boost…"
        case .setCameraLight(let on): return on ? "Turning on camera light…" : "Turning off camera light…"
        case .setSiren(let on): return on ? "Turning on siren…" : "Turning off siren…"
        }
    }

    static func powerStateText(device: Device) -> String {
        guard let power = DeviceStateReader.bool(device, .power) else { return "State unknown" }
        return power ? "On" : "Off"
    }

    /// Returns the reported HSV hue/saturation pair only when both backend
    /// values exist. Missing colour state must not be presented as confirmed
    /// white/red merely because a picker needs a local initial colour.
    static func reportedHSVState(device: Device) -> (hueDegrees: Int, saturationPercent: Int)? {
        guard let hue = DeviceStateReader.int(device, .hueDegrees),
              let saturation = DeviceStateReader.int(device, .saturationPercent) else {
            return nil
        }
        return (hue, saturation)
    }

    /// Resolves integration-family presentation hints from the shell-supplied
    /// explicit value first, then from the integration-instance ID prefix used
    /// throughout HomeCore (`ring.main`, `hive.main`, and so on). The fallback
    /// avoids losing Ring delay/Hive signal-unit honesty when a future shell
    /// forgets to pass the optional hint.
    static func resolvedIntegrationKind(device: Device, explicit: IntegrationKind?) -> IntegrationKind? {
        if let explicit { return explicit }
        let prefix = device.integrationID.rawValue.split(separator: ".").first.map(String.init) ?? device.integrationID.rawValue
        return IntegrationKind(rawValue: prefix)
    }

    // MARK: Read-only capability rows

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    static func readOnlyRows(
        for capability: Capability,
        device: Device,
        events: [DeviceDetailEvent] = [],
        integrationKind: IntegrationKind? = nil,
        now: Date,
        formatters: DeviceDetailFormatters = .default
    ) -> [ReadOnlyValueRow] {
        switch capability {
        case .temperatureSensor:
            return [temperatureRow(device: device, formatters: formatters)]
        case .humiditySensor:
            return [humidityRow(device: device, formatters: formatters)]
        case .motionSensor:
            return [motionSensorRow(device: device)]
        case .contactSensor:
            return [contactRow(device: device)]
        case .battery:
            return batteryRows(device: device, formatters: formatters)
        case .connectivity:
            return connectivityRows(device: device, integrationKind: integrationKind, formatters: formatters)
        case .energyMetering(let metering):
            return energyRows(device: device, capability: metering, formatters: formatters)
        case .camera(let camera):
            return cameraRows(device: device, capability: camera, integrationKind: integrationKind, ringLiveViewEnabled: RingLiveViewFeature.isEnabled)
        case .motionEvents(let eventCapability):
            return eventRows(
                kind: .motion,
                capability: eventCapability,
                events: events,
                integrationKind: integrationKind,
                now: now
            )
        case .dingEvents(let eventCapability):
            return eventRows(
                kind: .ding,
                capability: eventCapability,
                events: events,
                integrationKind: integrationKind,
                now: now
            )
        default:
            return []
        }
    }

    static func temperatureRow(device: Device, formatters: DeviceDetailFormatters = .default) -> ReadOnlyValueRow {
        let value = DeviceStateReader.double(device, .temperatureCelsius)
        return ReadOnlyValueRow(
            id: "temperature",
            title: "Temperature",
            value: value.map(formatters.celsius) ?? "Unavailable",
            detail: nil,
            symbolName: SymbolCatalog.spec(for: .temperatureSensor).inactiveName
        )
    }

    static func humidityRow(device: Device, formatters: DeviceDetailFormatters = .default) -> ReadOnlyValueRow {
        let value = DeviceStateReader.double(device, .humidityPercent)
        return ReadOnlyValueRow(
            id: "humidity",
            title: "Humidity",
            value: value.map { formatters.percent(Int($0.rounded())) } ?? "Unavailable",
            detail: nil,
            symbolName: SymbolCatalog.spec(for: .humiditySensor).inactiveName
        )
    }

    static func motionSensorRow(device: Device) -> ReadOnlyValueRow {
        let detected = DeviceStateReader.bool(device, .motionDetected)
        return ReadOnlyValueRow(
            id: "motion",
            title: "Motion",
            value: detected.map { $0 ? "Motion detected" : "No motion" } ?? "State unknown",
            detail: "Current state is poll-derived, not realtime.",
            symbolName: SymbolCatalog.spec(for: .motionSensor).name(isActive: detected == true)
        )
    }

    static func contactRow(device: Device) -> ReadOnlyValueRow {
        let open = DeviceStateReader.bool(device, .contactOpen)
        return ReadOnlyValueRow(
            id: "contact",
            title: "Contact",
            value: open.map { $0 ? "Open" : "Closed" } ?? "State unknown",
            detail: nil,
            symbolName: SymbolCatalog.spec(for: .contactSensor).activeName
        )
    }

    static func batteryRows(device: Device, formatters: DeviceDetailFormatters = .default) -> [ReadOnlyValueRow] {
        let percent = DeviceStateReader.int(device, .batteryPercent)
        var rows = [
            ReadOnlyValueRow(
                id: "battery.level",
                title: "Battery level",
                value: percent.map(formatters.percent) ?? "Unavailable",
                detail: device.metadata["ring.batteryAlert"] == "lowest" ? "Battery empty · charge camera" : nil,
                symbolName: percent.map { SymbolCatalog.batterySymbolName(percent: $0) }
            )
        ]
        if let low = DeviceStateReader.bool(device, .batteryLow) {
            rows.append(ReadOnlyValueRow(
                id: "battery.low",
                title: "Low battery",
                value: low ? "Low" : "Not low",
                detail: nil,
                symbolName: low ? SymbolCatalog.status.warningDegraded.activeName : SymbolCatalog.status.readySuccess.activeName
            ))
        }
        return rows
    }

    static func connectivityRows(
        device: Device,
        integrationKind: IntegrationKind? = nil,
        formatters: DeviceDetailFormatters = .default
    ) -> [ReadOnlyValueRow] {
        let reportedOnline = DeviceStateReader.bool(device, .online)
        let statusValue: String
        let statusSymbol: String
        if reportedOnline == false || device.connectivity == .offline || !device.state.isReachable {
            statusValue = "Offline"
            statusSymbol = SymbolCatalog.status.connectivityOffline.activeName
        } else if device.connectivity == .degraded {
            statusValue = "Degraded"
            statusSymbol = SymbolCatalog.status.connectivityDegraded.activeName
        } else if reportedOnline == true || device.connectivity == .online {
            statusValue = "Online"
            statusSymbol = SymbolCatalog.status.connectivityOnline.activeName
        } else {
            statusValue = "Availability unknown"
            statusSymbol = SymbolCatalog.status.unknownFallback.activeName
        }

        let connectionDetail: String?
        if device.metadata["ring.connection"] == "offline" {
            connectionDetail = "Ring reports disconnected"
        } else {
            connectionDetail = nil
        }
        var rows = [ReadOnlyValueRow(
            id: "connectivity.status",
            title: "Connection",
            value: statusValue,
            detail: connectionDetail,
            symbolName: statusSymbol
        )]

        if let signal = DeviceStateReader.int(device, .signalStrength) {
            let value: String
            var detail: String?
            if signal < 0 {
                value = formatters.decibelMilliwatts(signal)
            } else if integrationKind == .hive {
                value = formatters.percent(signal)
            } else {
                value = formatters.integer(signal)
                detail = "Signal units aren’t reported by the backend for this integration."
            }
            rows.append(ReadOnlyValueRow(
                id: "connectivity.signal",
                title: "Signal",
                value: value,
                detail: detail,
                symbolName: SymbolCatalog.spec(for: .connectivity).activeName
            ))
        }
        return rows
    }

    static func energyRows(
        device: Device,
        capability: EnergyMeteringCapability,
        formatters: DeviceDetailFormatters = .default
    ) -> [ReadOnlyValueRow] {
        var rows: [ReadOnlyValueRow] = []
        for measurementKey in capability.measurementKeys {
            switch measurementKey {
            // `energyWatts` is the documented contract key; `currentPowerWatts`
            // is the adapter's existing capability-label alias for the same
            // canonical state key.
            case "energyWatts", "currentPowerWatts":
                rows.append(ReadOnlyValueRow(
                    id: "energy.current",
                    title: "Power now",
                    value: DeviceStateReader.double(device, .energyWatts).map(formatters.watts) ?? "Unavailable",
                    detail: nil,
                    symbolName: SymbolCatalog.spec(for: .energyMetering).activeName
                ))
            case "todayEnergyKWh":
                rows.append(ReadOnlyValueRow(
                    id: "energy.today",
                    title: "Energy today",
                    value: DeviceStateReader.double(device, .todayEnergyKWh).map(formatters.kilowattHours) ?? "Unavailable",
                    detail: nil,
                    symbolName: SymbolCatalog.spec(for: .energyMetering).activeName
                ))
            case "monthEnergyKWh":
                rows.append(ReadOnlyValueRow(
                    id: "energy.month",
                    title: "Energy this month",
                    value: DeviceStateReader.double(device, .monthEnergyKWh).map(formatters.kilowattHours) ?? "Unavailable",
                    detail: nil,
                    symbolName: SymbolCatalog.spec(for: .energyMetering).activeName
                ))
            default:
                // Unknown measurement labels are omitted rather than inventing
                // units or semantics the backend does not define.
                continue
            }
        }
        if rows.isEmpty {
            rows.append(ReadOnlyValueRow(
                id: "energy.none",
                title: "Energy",
                value: "No energy measurements reported",
                detail: nil,
                symbolName: SymbolCatalog.spec(for: .energyMetering).inactiveName
            ))
        }
        return rows
    }

    // MARK: Camera and event honesty

    static func cameraRows(
        device: Device,
        capability: CameraCapability,
        integrationKind: IntegrationKind? = nil,
        ringLiveViewEnabled: Bool = false
    ) -> [ReadOnlyValueRow] {
        let isRing = resolvedIntegrationKind(device: device, explicit: integrationKind) == .ring
        let isSampleDevice = device.metadata["homeos.sample"] == "true"
        let liveDetail: String
        let ringLiveViewOffered = isRing && !isSampleDevice && ringLiveViewEnabled && device.metadata["ring.liveViewDisabled"] != "true" && device.metadata["ring.videoEndToEndEncryption"] != "true"
        if ringLiveViewOffered {
            liveDetail = "Start live view above. It uses Ring’s own connection, one camera at a time, only while HOMEos is open."
        } else if capability.supportsLiveStream {
            liveDetail = "The integration reports live-stream capability, but no live-view surface is attached here."
        } else if device.metadata["ring.liveViewDisabled"] == "true" {
            liveDetail = "Ring reports live view is disabled for this camera. Live view isn’t available in HOMEos."
        } else if device.metadata["ring.videoEndToEndEncryption"] == "true" {
            liveDetail = "Ring reports video end-to-end encryption. Live view isn’t available in HOMEos for this camera."
        } else if isRing {
            liveDetail = "Live view isn’t available for this camera."
        } else {
            liveDetail = "Live view isn’t available for this camera."
        }

        let snapshotDetail: String
        if capability.supportsSnapshot, isRing, isSampleDevice {
            snapshotDetail = "Sample mode does not fetch snapshots; no fake snapshot is shown."
        } else if capability.supportsSnapshot, isRing {
            snapshotDetail = "HOMEos can fetch a still snapshot on demand. It is never live view. Availability can depend on connection, subscription and encryption."
        } else if capability.supportsSnapshot {
            snapshotDetail = "Snapshot access is adapter-specific and never implies live view. Availability can depend on connection, subscription and encryption."
        } else {
            snapshotDetail = "Snapshot isn’t available for this camera."
        }

        var recordingDetail: String
        if capability.supportsRecordingHistory, isRing, isSampleDevice {
            recordingDetail = "Sample mode does not fetch recordings; no fake recording is shown."
        } else if capability.supportsRecordingHistory, isRing {
            recordingDetail = "Eligible Ring events may offer recording playback. Availability depends on connection, subscription and encryption."
        } else if capability.supportsRecordingHistory {
            recordingDetail = "Recording history depends on connection, subscription and encryption."
        } else if isRing && device.metadata["ring.recordingSubscriptionInactive"] == "true" {
            recordingDetail = "Recording isn’t available for this camera. Ring reports no active recording subscription."
        } else {
            recordingDetail = "Recording isn’t available for this camera."
        }
        if device.metadata["ring.videoEndToEndEncryption"] == "true" {
            recordingDetail += " Ring reports video end-to-end encryption. Encrypted recordings can’t be played in HOMEos; older unencrypted recordings may remain available."
        }
        if device.metadata["ring.edgeLocalStorage"] == "true" {
            recordingDetail += " Ring Edge/local storage can affect availability."
        }

        let snapshotValue: String
        if !capability.supportsSnapshot {
            snapshotValue = "Unavailable"
        } else if isRing && isSampleDevice {
            snapshotValue = "Not fetched in sample"
        } else {
            snapshotValue = isRing ? "Available on demand" : "Adapter-specific"
        }

        let recordingValue: String
        if !capability.supportsRecordingHistory {
            recordingValue = "Unavailable"
        } else if isRing && isSampleDevice {
            recordingValue = "Not fetched in sample"
        } else {
            recordingValue = isRing ? "Depends on event/access" : "Depends on subscription"
        }

        return [
            ReadOnlyValueRow(
                id: "camera.live",
                title: "Live view",
                value: ringLiveViewOffered ? "On request" : (capability.supportsLiveStream ? "Unavailable here" : "Unavailable"),
                detail: liveDetail,
                symbolName: SymbolCatalog.spec(for: .camera).inactiveName
            ),
            ReadOnlyValueRow(
                id: "camera.snapshot",
                title: "Snapshot",
                value: snapshotValue,
                detail: snapshotDetail,
                symbolName: SymbolCatalog.spec(for: .camera).inactiveName
            ),
            ReadOnlyValueRow(
                id: "camera.recording",
                title: "Recording",
                value: recordingValue,
                detail: recordingDetail,
                symbolName: SymbolCatalog.spec(for: .camera).inactiveName
            )
        ]
    }

    static func eventRows(
        kind: DeviceDetailEvent.Kind,
        capability: EventCapability,
        events: [DeviceDetailEvent],
        integrationKind: IntegrationKind? = nil,
        now: Date
    ) -> [ReadOnlyValueRow] {
        let matching = events
            .filter { $0.kind == kind }
            .max { $0.occurredAt < $1.occurredAt }

        let title = kind == .motion ? "Latest motion" : "Latest doorbell ding"
        let noneValue = kind == .motion ? "No recent motion events" : "No recent doorbell events"
        let symbol = SymbolCatalog.spec(for: kind == .motion ? .motionEvents : .dingEvents).name(isActive: matching != nil)
        var detailParts: [String] = []
        if integrationKind == .ring {
            detailParts.append("Ring history can be delayed.")
        } else if let expiresAfterSeconds = capability.expiresAfterSeconds {
            detailParts.append("Event activation expires after \(eventExpiryDescription(seconds: expiresAfterSeconds)).")
        } else {
            detailParts.append("Event history is poll-derived, not realtime.")
        }

        guard let latest = matching else {
            return [ReadOnlyValueRow(
                id: "event.\(kind.rawValue)",
                title: title,
                value: noneValue,
                detail: detailParts.joined(separator: " "),
                symbolName: symbol
            )]
        }

        if let summary = latest.summary, !summary.isEmpty {
            detailParts.insert(sentenceTerminated(summary), at: 0)
        }
        let age = coarseAge(from: latest.occurredAt, to: now)
        let ageText = age == "just now" ? "just now" : "about \(age)"
        return [ReadOnlyValueRow(
            id: "event.\(kind.rawValue)",
            title: title,
            value: "Detected \(ageText)",
            detail: detailParts.joined(separator: " "),
            symbolName: symbol
        )]
    }

    private static func eventExpiryDescription(seconds: Int) -> String {
        let positiveSeconds = max(1, seconds)
        if positiveSeconds % 60 == 0 {
            let minutes = positiveSeconds / 60
            return minutes == 1 ? "1 min" : "\(minutes) min"
        }
        return positiveSeconds == 1 ? "1 sec" : "\(positiveSeconds) sec"
    }

    /// Keeps backend event summaries concise without producing run-on copy
    /// when delay/context guidance is appended.
    private static func sentenceTerminated(_ text: String) -> String {
        if text.hasSuffix(".") || text.hasSuffix("!") || text.hasSuffix("?") || text.hasSuffix("…") {
            return text
        }
        return "\(text)."
    }

    // MARK: Mode and state labels

    static func heatingActionTitle(_ action: HeatingAction?) -> String {
        switch action {
        case .heating: return "Heating"
        case .idle: return "Idle"
        case .off: return "Off"
        case .unknown, nil: return "Heating state unknown"
        }
    }
}

/// Duration draft for heating and hot-water boost controls. Duration buttons
/// are explicit local edits; only the final review action produces a command
/// proposal. When the backend capability does not report a maximum there is no
/// invented hard maximum, but decrementing never goes below the backend-valid
/// positive minimum of one minute.
struct BoostDurationDraft: Equatable, Sendable {
    static let minimumMinutes = 1
    static let defaultMinutes = 30
    static let adjustmentStepMinutes = 15

    private(set) var minutes: Int
    var maximumMinutes: Int?

    init(minutes: Int = BoostDurationDraft.defaultMinutes, maximumMinutes: Int? = nil) {
        self.maximumMinutes = maximumMinutes
        self.minutes = Self.clamped(minutes, maximumMinutes: maximumMinutes)
    }

    mutating func increment() {
        minutes = Self.clamped(minutes + Self.adjustmentStepMinutes, maximumMinutes: maximumMinutes)
    }

    mutating func decrement() {
        minutes = Self.clamped(minutes - Self.adjustmentStepMinutes, maximumMinutes: maximumMinutes)
    }

    static func clamped(_ minutes: Int, maximumMinutes: Int?) -> Int {
        var result = max(Self.minimumMinutes, minutes)
        if let maximumMinutes {
            result = min(result, maximumMinutes)
        }
        return result
    }
}
