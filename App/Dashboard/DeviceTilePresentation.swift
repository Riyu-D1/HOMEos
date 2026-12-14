import Foundation
import HomeAppCore
import HomeCore

/// Accessibility copy for one tile's two separate control regions.
struct DeviceTileAccessibilityPresentation: Equatable, Sendable {
    /// Label for the large body region. For writable-power devices this is a
    /// power-control label; otherwise it is honestly a detail-action label.
    var bodyLabel: String
    /// Value/state text for the body region. Pending values are explicitly
    /// unconfirmed and never read as completed success.
    var bodyValue: String
    /// Optional action hint. Hints are used only when a truthful power target
    /// is known; unavailable controls rely on the visible/spoken state instead.
    var bodyHint: String?
    /// Label for the leading/top detail affordance.
    var detailLabel: String
}

/// Precomputed, view-independent presentation for one dashboard device tile.
///
/// The type deliberately separates three things that are easy to conflate:
///
/// - the last confirmed backend snapshot (`DevicePowerPresentation`);
/// - an unconfirmed pending command overlay (`visualState == .pending`);
/// - whether a quick power action can truthfully be offered right now.
///
/// A stale/offline last-known-on value is therefore still visible as copy, but
/// it neither brightens the tile nor provides a toggle target.
struct DeviceTilePresentation: Identifiable, Equatable, Sendable {
    var id: DeviceID
    var name: String
    var roomName: String?
    var showsRoomName: Bool
    var powerPresentation: DevicePowerPresentation
    var visualState: TileVisualState
    var symbolName: String
    var accent: Theme.CategoryAccent
    var stateText: String
    var errorText: String?
    var hasWritablePower: Bool
    var quickPowerTarget: Bool?
    var isQuickPowerEnabled: Bool
    var bodyOpensDetail: Bool
    var isBodyActionEnabled: Bool
    var accessibility: DeviceTileAccessibilityPresentation

    var isPending: Bool {
        powerPresentation.status == .pending
    }
}

/// Pure presenter for dashboard tiles. All capability/state decisions are
/// derived from HomeCore values rather than device names, model strings or
/// manufacturer guesses.
enum DeviceTilePresenter {
    static func presentation(
        for device: Device,
        roomName: String? = nil,
        pendingCommand: PendingCommand? = nil,
        adapterHealth: AdapterHealth? = nil,
        integrationDisplayName: String? = nil,
        commandError: CommandErrorState? = nil,
        showsRoomName: Bool = false,
        locale: Locale = .current,
        now: Date = Date()
    ) -> DeviceTilePresentation {
        let power = DevicePowerPresenter.presentation(
            for: device,
            pendingCommand: pendingCommand,
            adapterHealth: adapterHealth
        )
        let visualState = tileVisualState(for: power)
        let writablePower = hasWritablePower(device)
        let confirmedPower = (power.status == .on || power.status == .off) ? power.confirmedPower : nil
        let quickPowerTarget = writablePower ? confirmedPower.map { !$0 } : nil
        let quickPowerEnabled = quickPowerTarget != nil
        let bodyOpensDetail = !writablePower
        let stateText = stateText(
            for: device,
            adapterHealth: adapterHealth,
            integrationDisplayName: integrationDisplayName,
            locale: locale,
            now: now
        )
        let errorText = commandError.map(errorText(for:))
        let accessibility = accessibilityCopy(
            device: device,
            roomName: roomName,
            showsRoomName: showsRoomName,
            power: power,
            stateText: stateText,
            errorText: errorText,
            writablePower: writablePower,
            bodyOpensDetail: bodyOpensDetail,
            quickPowerTarget: quickPowerTarget
        )

        return DeviceTilePresentation(
            id: device.id,
            name: device.name,
            roomName: roomName,
            showsRoomName: showsRoomName,
            powerPresentation: power,
            visualState: visualState,
            symbolName: symbolName(for: device, visualState: visualState),
            accent: accent(for: device),
            stateText: stateText,
            errorText: errorText,
            hasWritablePower: writablePower,
            quickPowerTarget: quickPowerTarget,
            isQuickPowerEnabled: quickPowerEnabled,
            bodyOpensDetail: bodyOpensDetail,
            isBodyActionEnabled: bodyOpensDetail || quickPowerEnabled,
            accessibility: accessibility
        )
    }

    // MARK: Visual/power mapping

    private static func tileVisualState(for power: DevicePowerPresentation) -> TileVisualState {
        switch power.visualEmphasis {
        case .active:
            return .on
        case .pendingOn:
            return .pending(requestedActive: true)
        case .pendingOff, .pendingNeutral:
            // A pending command without a parseable requested power state is
            // still visually unconfirmed. The neutral/off requested treatment
            // is the conservative rendering because it does not brighten the
            // tile as if power had been requested on.
            return .pending(requestedActive: false)
        case .neutral:
            return .off
        }
    }

    private static func hasWritablePower(_ device: Device) -> Bool {
        guard case .power(let power)? = device.capability(.power) else { return false }
        return power.isWritable
    }

    // MARK: Truthful state copy

    private static func stateText(
        for device: Device,
        adapterHealth: AdapterHealth?,
        integrationDisplayName: String?,
        locale: Locale,
        now: Date
    ) -> String {
        if let availability = availabilityCopy(
            for: device,
            adapterHealth: adapterHealth,
            integrationDisplayName: integrationDisplayName
        ) {
            if availability == "May be stale" {
                if let snapshotValue = primarySnapshotValueText(for: device, locale: locale) {
                    return "\(availability) · \(snapshotValue) as of \(updateTimestampText(for: device.state.updatedAt, locale: locale, now: now))"
                }
                return availability
            }

            if availability == "State unknown" {
                // Connectivity can be unknown even when a cached snapshot still
                // carries a useful last-reported value. Preserve that value as
                // last-known evidence rather than either hiding it or treating
                // it as current.
                if let lastKnown = lastKnownValueText(for: device, locale: locale, now: now) {
                    return "Connection unknown · \(lastKnown)"
                }
                return availability
            }

            if let lastKnown = lastKnownValueText(for: device, locale: locale, now: now) {
                return "\(availability) · \(lastKnown)"
            }
            return availability
        }

        if let snapshotValue = primarySnapshotValueText(for: device, locale: locale) {
            return snapshotValue
        }
        if device.capabilities.isEmpty {
            return "No supported controls"
        }
        return "State unknown"
    }

    /// Highest-value evidence in the authoritative snapshot. The caller decides
    /// whether that snapshot may be presented as current or must be qualified
    /// as stale/last-known; this helper itself makes no freshness claim.
    /// Supplemental readings are capability/state evidence, not guessed controls.
    private static func primarySnapshotValueText(for device: Device, locale: Locale) -> String? {
        if device.capability(.power) != nil,
           let isOn = device.state[.power]?.boolValue {
            var parts = [isOn ? "On" : "Off"]
            // Brightness is shown only while powered on because for many
            // lights the stored level is a target rather than a current output
            // when the light is off.
            if isOn, let brightness = integerValue(device.state[.brightnessPercent]) {
                parts.append("\(brightness)%")
            }
            if isOn, let watts = device.state[.energyWatts]?.doubleValue {
                parts.append(formattedWatts(watts, locale: locale))
            }
            return parts.joined(separator: " · ")
        }

        return primaryReadingText(for: device, locale: locale)
    }

    /// User-facing integration names are display metadata, not trusted copy.
    /// Trim accidental whitespace and fall back to the generic integration
    /// wording when a provider/account has no meaningful display name.
    private static func normalizedIntegrationDisplayName(_ displayName: String?) -> String? {
        guard let trimmed = displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    /// Blocking/degraded certainty states shared by all device types. This is
    /// intentionally aligned with `DevicePowerPresenter`: authentication,
    /// configuration and offline integration states are never hidden merely
    /// because a device is not power-controllable.
    private static func availabilityCopy(
        for device: Device,
        adapterHealth: AdapterHealth?,
        integrationDisplayName: String?
    ) -> String? {
        let integrationName = normalizedIntegrationDisplayName(integrationDisplayName)
        if let adapterHealth {
            switch adapterHealth.state {
            case .unsupported:
                if let integrationName {
                    return "\(integrationName) unsupported"
                }
                return "Unsupported integration"
            case .notConfigured:
                if let integrationName {
                    return "\(integrationName) not set up"
                }
                return "Integration not set up"
            case .needsAuthentication:
                if let integrationName {
                    return "Sign in required for \(integrationName)"
                }
                return "Sign in required"
            case .offline:
                if let integrationName {
                    return "\(integrationName) offline"
                }
                return "Integration offline"
            case .authenticating, .ready, .degraded:
                break
            }
        }

        if device.connectivity == .offline || !device.state.isReachable {
            return "Offline"
        }
        if device.state.isStale {
            return "May be stale"
        }
        if device.connectivity == .unknown {
            return "State unknown"
        }
        return nil
    }

    /// Explicitly non-current value copy for offline/authentication-blocked or
    /// otherwise uncertain snapshots. The absolute update time remains true
    /// without a per-tile timer; the presenter is recomputed when meaningful
    /// HomeStore snapshots change.
    private static func lastKnownValueText(for device: Device, locale: Locale, now: Date) -> String? {
        let updated = updateTimestampText(for: device.state.updatedAt, locale: locale, now: now)
        if device.capability(.power) != nil,
           let power = device.state[.power]?.boolValue {
            return "Last known \(power ? "on" : "off"), updated \(updated)"
        }
        if let reading = primaryReadingText(for: device, locale: locale) {
            return "Last reported \(reading), updated \(updated)"
        }
        return nil
    }

    /// Highest-value read-only state/value line for non-power devices. It uses
    /// only evidence in `DeviceState`; absent readings remain unknown rather
    /// than becoming zero/off guesses.
    private static func primaryReadingText(for device: Device, locale: Locale) -> String? {
        if let temperature = device.state[.temperatureCelsius]?.doubleValue {
            let current = formattedCelsius(temperature, locale: locale)
            if device.state[.heatingAction]?.stringValue == HeatingAction.heating.rawValue {
                if let target = device.state[.targetTemperatureCelsius]?.doubleValue {
                    return "\(current) · Heating to \(formattedCelsius(target, locale: locale))"
                }
                return "\(current) · Heating"
            }
            if device.supports(.thermostat), let target = device.state[.targetTemperatureCelsius]?.doubleValue {
                return "\(current) · Target \(formattedCelsius(target, locale: locale))"
            }
            return current
        }

        if let humidity = integerValue(device.state[.humidityPercent]) {
            return "Humidity \(humidity)%"
        }
        if let motion = device.state[.motionDetected]?.boolValue {
            return motion ? "Motion detected" : "No motion detected"
        }
        if let contactOpen = device.state[.contactOpen]?.boolValue {
            return contactOpen ? "Contact open" : "Contact closed"
        }
        if let watts = device.state[.energyWatts]?.doubleValue {
            return formattedWatts(watts, locale: locale)
        }
        if let battery = integerValue(device.state[.batteryPercent]) {
            return "Battery \(battery)%"
        }
        return nil
    }

    // MARK: Command failure copy

    /// Short actionable failure copy. Raw adapter/backend error text is never
    /// forwarded into normal tile copy.
    private static func errorText(for error: CommandErrorState) -> String {
        switch error.kind {
        case .unsupportedCapability:
            return "This device doesn’t support that action."
        case .invalidValue:
            return "That value isn’t supported."
        case .deviceUnavailable:
            return "Device unavailable. Check the integration."
        case .rejected:
            return "Command rejected. Check the device."
        case .timedOut:
            return "No confirmation yet. Verify the device."
        case .failed:
            if case .setPower(let turningOn) = error.command {
                return "Couldn’t turn \(turningOn ? "on" : "off"). Try again."
            }
            return "Command failed. Try again."
        }
    }

    // MARK: Accessibility copy

    private static func accessibilityCopy(
        device: Device,
        roomName: String?,
        showsRoomName: Bool,
        power: DevicePowerPresentation,
        stateText: String,
        errorText: String?,
        writablePower: Bool,
        bodyOpensDetail: Bool,
        quickPowerTarget: Bool?
    ) -> DeviceTileAccessibilityPresentation {
        let detailNoun = writablePower ? "controls" : "details"
        let detailLabel = "Open \(device.name) \(detailNoun)"
        var bodyValue: String
        var bodyLabel: String
        var bodyHint: String?

        if power.status == .pending {
            // A malformed pending command without a requested power value is
            // still pending and therefore must not fall back to confirmed
            // state copy. The conservative off direction is only wording for
            // an impossible-by-construction case in HomeStore's power keying.
            bodyValue = TilePendingPresentation.pendingAccessibilityValue(turningOn: power.requestedPower ?? false)
        } else {
            bodyValue = stateText
        }
        if let errorText {
            bodyValue += " \(errorText)"
        }

        if bodyOpensDetail {
            bodyLabel = detailLabel
        } else {
            let subject: String
            if showsRoomName, let roomName, !roomName.isEmpty {
                subject = "\(device.name) in \(roomName)"
            } else {
                subject = device.name
            }
            bodyLabel = "\(subject), power button"
            if let quickPowerTarget {
                bodyHint = "Turns \(device.name) \(quickPowerTarget ? "on" : "off")."
            }
        }

        return DeviceTileAccessibilityPresentation(
            bodyLabel: bodyLabel,
            bodyValue: bodyValue,
            bodyHint: bodyHint,
            detailLabel: detailLabel
        )
    }

    // MARK: Symbols and accents

    private static func symbolName(for device: Device, visualState: TileVisualState) -> String {
        let active: Bool
        if isClimateDevice(device) {
            active = device.state[.heatingAction]?.stringValue == HeatingAction.heating.rawValue
        } else {
            active = visualState.presentsActive
        }

        if isLightingDevice(device) {
            return SymbolCatalog.lightPresence.name(isActive: active)
        }
        if device.supports(.thermostat) {
            return SymbolCatalog.symbolName(for: .thermostat, isActive: active)
        }
        if device.supports(.heatingBoost) || device.supports(.heatOnDemand) {
            return SymbolCatalog.symbolName(for: .heatOnDemand, isActive: active)
        }
        if device.supports(.hotWater) {
            return SymbolCatalog.symbolName(for: .hotWater, isActive: active)
        }
        if device.supports(.camera) {
            return SymbolCatalog.symbolName(for: .camera, isActive: false)
        }
        if device.supports(.power) {
            return SymbolCatalog.symbolName(for: .power, isActive: active)
        }
        if device.supports(.motionSensor) || device.supports(.motionEvents) {
            return SymbolCatalog.symbolName(for: .motionSensor, isActive: active)
        }
        if device.supports(.dingEvents) {
            return SymbolCatalog.symbolName(for: .dingEvents, isActive: false)
        }
        if device.supports(.temperatureSensor) {
            return SymbolCatalog.symbolName(for: .temperatureSensor, isActive: false)
        }
        if device.supports(.humiditySensor) {
            return SymbolCatalog.symbolName(for: .humiditySensor, isActive: true)
        }
        if device.supports(.contactSensor) {
            return SymbolCatalog.symbolName(for: .contactSensor, isActive: device.state[.contactOpen]?.boolValue == true)
        }
        if device.supports(.energyMetering) {
            return SymbolCatalog.symbolName(for: .energyMetering, isActive: active)
        }
        if device.supports(.battery) {
            return SymbolCatalog.spec(for: .battery).activeName
        }
        if device.supports(.siren) {
            return SymbolCatalog.symbolName(for: .siren, isActive: device.state[.sirenActive]?.boolValue == true)
        }
        return SymbolCatalog.status.unknownFallback.activeName
    }

    private static func accent(for device: Device) -> Theme.CategoryAccent {
        if isLightingDevice(device) {
            return Theme.Accents.lights
        }
        if isClimateDevice(device) {
            return device.state[.heatingAction]?.stringValue == HeatingAction.heating.rawValue
                ? Theme.Accents.climateHeating
                : Theme.Accents.neutral
        }
        if isSecurityDevice(device) {
            return Theme.Accents.securityCamera
        }
        if device.supports(.power) || device.supports(.energyMetering) {
            return Theme.Accents.plugs
        }
        return Theme.Accents.neutral
    }

    private static func isLightingDevice(_ device: Device) -> Bool {
        device.supports(.brightness)
            || device.supports(.colorHSV)
            || device.supports(.colorTemperature)
            || device.supports(.lightEffect)
    }

    private static func isClimateDevice(_ device: Device) -> Bool {
        device.supports(.thermostat)
            || device.supports(.heatingBoost)
            || device.supports(.heatOnDemand)
            || device.supports(.hotWater)
    }

    private static func isSecurityDevice(_ device: Device) -> Bool {
        device.supports(.camera)
            || device.supports(.motionSensor)
            || device.supports(.motionEvents)
            || device.supports(.dingEvents)
            || device.supports(.contactSensor)
            || device.supports(.siren)
    }

    // MARK: Small value-formatting helpers

    private static func integerValue(_ value: StateValue?) -> Int? {
        guard let value else { return nil }
        if let int = value.intValue { return int }
        if let double = value.doubleValue { return Int(double.rounded()) }
        return nil
    }

    private static func formattedCelsius(_ value: Double, locale: Locale) -> String {
        let number = String(format: "%.1f", locale: locale, arguments: [value])
        return "\(number)°C"
    }

    private static func formattedWatts(_ value: Double, locale: Locale) -> String {
        let number = String(format: "%.0f", locale: locale, arguments: [value])
        return "\(number) W"
    }

    /// Concise absolute update timestamp. Same-day values use only local time
    /// (matching the compact copy guidance); older values include the local
    /// date so an overnight/background-stale snapshot cannot masquerade as a
    /// same-day time. Formatting happens in the presentation layer outside
    /// SwiftUI `body`, satisfying the A8 rendering-work rule.
    private static func updateTimestampText(for date: Date, locale: Locale, now: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeStyle = .short
        if Calendar.current.isDate(date, inSameDayAs: now) {
            formatter.dateStyle = .none
        } else {
            formatter.dateStyle = .short
        }
        return formatter.string(from: date)
    }
}
