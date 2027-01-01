import Foundation
import HomeCore

/// Identifies one logical control on one device for duplicate-command prevention.
///
/// The backend `DeviceCommand.capabilityKind` is the correct control boundary for the
/// first app model: commands for the same capability can affect one another even when
/// their exact values differ, so a second submission for the same device/capability is
/// rejected while the first is pending.
public struct PendingCommandKey: Hashable, Sendable {
    public var deviceID: DeviceID
    public var control: CapabilityKind

    public init(deviceID: DeviceID, control: CapabilityKind) {
        self.deviceID = deviceID
        self.control = control
    }
}

/// A command that has been submitted but has not yet been confirmed by an
/// authoritative device snapshot.
public struct PendingCommand: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let key: PendingCommandKey
    public let command: DeviceCommand
    public let startedAt: Date
    public let timeoutAt: Date

    public init(id: UUID = UUID(), key: PendingCommandKey, command: DeviceCommand, startedAt: Date, timeoutAt: Date) {
        self.id = id
        self.key = key
        self.command = command
        self.startedAt = startedAt
        self.timeoutAt = timeoutAt
    }

    public var deviceID: DeviceID { key.deviceID }
    public var control: CapabilityKind { key.control }

    /// Requested power state for power commands. This is intentionally separate
    /// from the authoritative `Device` snapshot so views can show an explicitly
    /// unconfirmed overlay without mutating confirmed state.
    public var requestedPowerState: Bool? {
        if case .setPower(let isOn) = command {
            return isOn
        }
        return nil
    }
}

/// A sensitive command that must be explicitly approved by the user before it can
/// be submitted to `HomeController.execute`.
public struct SensitiveCommandRequest: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let key: PendingCommandKey
    public let command: DeviceCommand
    public let createdAt: Date

    public init(id: UUID = UUID(), key: PendingCommandKey, command: DeviceCommand, createdAt: Date = Date()) {
        self.id = id
        self.key = key
        self.command = command
        self.createdAt = createdAt
    }

    public var deviceID: DeviceID { key.deviceID }
    public var control: CapabilityKind { key.control }
}

public enum CommandFailureKind: String, Codable, Sendable {
    case unsupportedCapability
    case invalidValue
    case deviceUnavailable
    case rejected
    case failed
    case timedOut
}

/// Structured recovery guidance. The view layer owns final localized copy, but the
/// action is stable enough to drive buttons such as retry or opening integration state.
public enum CommandFailureAction: String, Codable, Sendable {
    case adjustCommand
    case checkDeviceOrIntegration
    case tryAgain
    case verifyDeviceState
}

/// A durable, actionable command failure for one device/control pair.
///
/// Adapter error text is deliberately not copied here. Backend error text can contain
/// implementation detail and, despite redaction, is not appropriate as normal UI copy.
public struct CommandErrorState: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let key: PendingCommandKey
    public let command: DeviceCommand
    public let kind: CommandFailureKind
    public let action: CommandFailureAction
    public let detail: String?
    public let occurredAt: Date

    public init(
        id: UUID = UUID(),
        key: PendingCommandKey,
        command: DeviceCommand,
        kind: CommandFailureKind,
        action: CommandFailureAction,
        detail: String? = nil,
        occurredAt: Date = Date()
    ) {
        self.id = id
        self.key = key
        self.command = command
        self.kind = kind
        self.action = action
        self.detail = detail
        self.occurredAt = occurredAt
    }

    public var deviceID: DeviceID { key.deviceID }
    public var control: CapabilityKind { key.control }
}

/// Immediate result of attempting to submit a command. Execution itself is
/// asynchronous and is represented through `HomeStore.pendingCommands` and
/// `HomeStore.commandErrors` rather than by blocking the UI.
public enum CommandSubmissionOutcome: Hashable, Sendable {
    case started(PendingCommand)
    case confirmationRequired(SensitiveCommandRequest)
    case duplicate(PendingCommand)
    case invalid(CommandErrorState)
    case unavailable(CommandErrorState)
}

/// Internal state confirmation matcher for commands that have a canonical state key.
/// A confirmed adapter result alone is not treated as visual state confirmation when
/// the device exposes a state value that should reflect the write.
struct CommandStateExpectation: Sendable {
    private let matches: @Sendable (DeviceState) -> Bool

    init(matches: @escaping @Sendable (DeviceState) -> Bool) {
        self.matches = matches
    }

    func isConfirmed(by state: DeviceState) -> Bool {
        matches(state)
    }

    static func forCommand(_ command: DeviceCommand) -> CommandStateExpectation? {
        switch command {
        case .setPower(let isOn):
            return CommandStateExpectation { $0[.power]?.boolValue == isOn }
        case .setBrightness(let percent):
            return CommandStateExpectation { numericValue($0[.brightnessPercent], equals: Double(percent)) }
        case .setColorHSV(let hue, let saturation, let brightness):
            return CommandStateExpectation { state in
                guard numericValue(state[.hueDegrees], equals: Double(hue)),
                      numericValue(state[.saturationPercent], equals: Double(saturation)) else {
                    return false
                }
                if let brightness {
                    return numericValue(state[.brightnessPercent], equals: Double(brightness))
                }
                return true
            }
        case .setColorTemperature(let kelvin, let brightness):
            return CommandStateExpectation { state in
                guard numericValue(state[.colorTemperatureKelvin], equals: Double(kelvin)) else {
                    return false
                }
                // Some ecosystems cannot atomically write brightness with colour temperature.
                // When a brightness was accepted as part of the command, require it too.
                if let brightness {
                    return numericValue(state[.brightnessPercent], equals: Double(brightness))
                }
                return true
            }
        case .setLightEffect(let effectID):
            return CommandStateExpectation { $0[.lightEffectID]?.stringValue == effectID }
        case .clearLightEffect:
            return CommandStateExpectation { state in
                guard let value = state[.lightEffectID] else { return true }
                if value == .null { return true }
                return value.stringValue?.isEmpty == true
            }
        case .setThermostatSetpoint(let celsius):
            return CommandStateExpectation { numericValue($0[.targetTemperatureCelsius], equals: celsius, tolerance: 0.05) }
        case .setThermostatMode(let mode):
            return CommandStateExpectation { $0[.thermostatMode]?.stringValue == mode.rawValue }
        case .startHeatingBoost(let requestedMinutes, let targetCelsius):
            return CommandStateExpectation { state in
                // Verify the boost target and that the remaining time is a
                // plausible countdown for the requested duration, rather than
                // accepting any positive number as confirmation.
                guard let remaining = numericValue(state[.boostRemainingMinutes]),
                      remaining > 0,
                      remaining <= Double(requestedMinutes) + 1,
                      let target = numericValue(state[.targetTemperatureCelsius]) else {
                    return false
                }
                return abs(target - targetCelsius) <= 0.05
            }
        case .stopHeatingBoost:
            return CommandStateExpectation { state in
                guard let value = state[.boostRemainingMinutes] else { return true }
                if value == .null { return true }
                return numericValue(value).map { $0 <= 0 } ?? false
            }
        case .setHeatOnDemand(let enabled):
            return CommandStateExpectation { $0[.heatOnDemandEnabled]?.boolValue == enabled }
        case .setHotWaterMode(let mode):
            return CommandStateExpectation { $0[.hotWaterMode]?.stringValue == mode.rawValue }
        case .startHotWaterBoost:
            return CommandStateExpectation { state in
                guard let minutes = numericValue(state[.boostRemainingMinutes]) else { return false }
                return minutes > 0
            }
        case .stopHotWaterBoost:
            return CommandStateExpectation { state in
                guard let value = state[.boostRemainingMinutes] else { return true }
                if value == .null { return true }
                return numericValue(value).map { $0 <= 0 } ?? false
            }
        case .setCameraLight(let isOn):
            return CommandStateExpectation { $0[.cameraLightOn]?.boolValue == isOn }
        case .setSiren(let active):
            return CommandStateExpectation { $0[.sirenActive]?.boolValue == active }
        }
    }

    private static func numericValue(_ value: StateValue?, equals expected: Double, tolerance: Double = 0.5) -> Bool {
        guard let actual = numericValue(value) else { return false }
        return abs(actual - expected) <= tolerance
    }

    private static func numericValue(_ value: StateValue?) -> Double? {
        value?.doubleValue
    }
}

func commandIsConfirmedByDevice(_ command: DeviceCommand, device: Device) -> Bool {
    guard device.connectivity != .offline,
          device.connectivity != .unknown,
          device.state.isReachable,
          !device.state.isStale,
          let expectation = CommandStateExpectation.forCommand(command) else {
        return false
    }
    return expectation.isConfirmed(by: device.state)
}
