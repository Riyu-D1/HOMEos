import Foundation

public enum CommandSensitivity: String, Codable, Sendable {
    case normal
    case sensitive
}

public enum DeviceCommand: Hashable, Codable, Sendable {
    case setPower(Bool)
    case setBrightness(percent: Int)
    case setColorHSV(hue: Int, saturation: Int, brightness: Int?)
    case setColorTemperature(kelvin: Int, brightness: Int?)
    case setLightEffect(effectID: String)
    case clearLightEffect
    case setThermostatSetpoint(celsius: Double)
    case setThermostatMode(ThermostatMode)
    case startHeatingBoost(minutes: Int, targetCelsius: Double)
    case stopHeatingBoost
    case setHeatOnDemand(Bool)
    case setHotWaterMode(HotWaterMode)
    case startHotWaterBoost(minutes: Int)
    case stopHotWaterBoost
    case setCameraLight(Bool)
    case setSiren(Bool)

    public var sensitivity: CommandSensitivity {
        switch self {
        case .setThermostatSetpoint, .setThermostatMode, .startHeatingBoost, .stopHeatingBoost,
             .setHotWaterMode, .startHotWaterBoost, .stopHotWaterBoost, .setHeatOnDemand, .setSiren:
            return .sensitive
        default:
            return .normal
        }
    }

    public var capabilityKind: CapabilityKind {
        switch self {
        case .setPower: return .power
        case .setBrightness: return .brightness
        case .setColorHSV: return .colorHSV
        case .setColorTemperature: return .colorTemperature
        case .setLightEffect, .clearLightEffect: return .lightEffect
        case .setThermostatSetpoint, .setThermostatMode: return .thermostat
        case .startHeatingBoost, .stopHeatingBoost: return .heatingBoost
        case .setHeatOnDemand: return .heatOnDemand
        case .setHotWaterMode, .startHotWaterBoost, .stopHotWaterBoost: return .hotWater
        case .setCameraLight: return .cameraLight
        case .setSiren: return .siren
        }
    }
}

public enum CommandValidationError: Error, Equatable, Sendable, CustomStringConvertible {
    case unsupportedCapability(CapabilityKind)
    case invalidValue(String)

    public var description: String {
        switch self {
        case .unsupportedCapability(let kind): return "Device does not support capability \(kind.rawValue)"
        case .invalidValue(let message): return message
        }
    }
}

public enum CommandResultStatus: String, Codable, Sendable {
    case accepted
    case completed
    case rejected
}

public struct CommandResult: Hashable, Codable, Sendable {
    public var deviceID: DeviceID
    public var command: DeviceCommand
    public var status: CommandResultStatus
    public var refreshPerformed: Bool
    public var message: String?
    public var completedAt: Date

    public init(deviceID: DeviceID, command: DeviceCommand, status: CommandResultStatus, refreshPerformed: Bool = false, message: String? = nil, completedAt: Date = Date()) {
        self.deviceID = deviceID
        self.command = command
        self.status = status
        self.refreshPerformed = refreshPerformed
        self.message = message
        self.completedAt = completedAt
    }
}

public extension Device {
    func validate(_ command: DeviceCommand) throws {
        guard let capability = capability(command.capabilityKind) else {
            throw CommandValidationError.unsupportedCapability(command.capabilityKind)
        }

        switch (command, capability) {
        case (.setPower, .power(let power)) where !power.isWritable:
            throw CommandValidationError.invalidValue("Power is read-only on this device")
        case (.setBrightness(let percent), .brightness(let brightness)):
            guard percent >= brightness.minimumPercent && percent <= brightness.maximumPercent else {
                throw CommandValidationError.invalidValue("Brightness must be \(brightness.minimumPercent)...\(brightness.maximumPercent) percent")
            }
        case (.setColorHSV(let hue, let saturation, let brightness), .colorHSV(let color)):
            guard hue >= 0 && hue <= color.maximumHueDegrees else {
                throw CommandValidationError.invalidValue("Hue must be 0...\(color.maximumHueDegrees) degrees")
            }
            guard saturation >= 0 && saturation <= 100 else {
                throw CommandValidationError.invalidValue("Saturation must be 0...100 percent")
            }
            if let brightness, brightness < 0 || brightness > 100 {
                throw CommandValidationError.invalidValue("HSV brightness must be 0...100 percent")
            }
        case (.setColorTemperature(let kelvin, _), .colorTemperature(let range)):
            guard kelvin >= range.minimumKelvin && kelvin <= range.maximumKelvin else {
                throw CommandValidationError.invalidValue("Colour temperature must be \(range.minimumKelvin)...\(range.maximumKelvin) K")
            }
        case (.setLightEffect(let effectID), .lightEffect(let effects)):
            guard effects.effectIDs.contains(effectID) else {
                throw CommandValidationError.invalidValue("Unsupported light effect \(effectID)")
            }
        case (.setThermostatSetpoint(let celsius), .thermostat(let thermostat)):
            guard celsius >= thermostat.minimumCelsius && celsius <= thermostat.maximumCelsius else {
                throw CommandValidationError.invalidValue("Setpoint must be \(thermostat.minimumCelsius)...\(thermostat.maximumCelsius) °C")
            }
        case (.setThermostatMode(let mode), .thermostat(let thermostat)):
            guard thermostat.modes.contains(mode) else {
                throw CommandValidationError.invalidValue("Unsupported thermostat mode \(mode.rawValue)")
            }
        case (.startHeatingBoost(let minutes, let target), .heatingBoost(let boost)):
            guard minutes > 0 else {
                throw CommandValidationError.invalidValue("Boost minutes must be positive")
            }
            if let maximumMinutes = boost.maximumMinutes {
                guard minutes <= maximumMinutes else {
                    throw CommandValidationError.invalidValue("Boost minutes must be 1...\(maximumMinutes)")
                }
            }
            guard target >= boost.minimumCelsius && target <= boost.maximumCelsius else {
                throw CommandValidationError.invalidValue("Boost target must be \(boost.minimumCelsius)...\(boost.maximumCelsius) °C")
            }
        case (.setHotWaterMode(let mode), .hotWater(let hotWater)):
            guard hotWater.modes.contains(mode) else {
                throw CommandValidationError.invalidValue("Unsupported hot water mode \(mode.rawValue)")
            }
        case (.startHotWaterBoost(let minutes), .hotWater(let hotWater)):
            guard hotWater.supportsBoost else {
                throw CommandValidationError.invalidValue("Hot water boost is not supported")
            }
            guard minutes > 0 else {
                throw CommandValidationError.invalidValue("Boost minutes must be positive")
            }
        default:
            break
        }
    }
}
