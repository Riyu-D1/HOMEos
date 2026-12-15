import Foundation

public enum CapabilityKind: String, Codable, Sendable, CaseIterable {
    case power
    case brightness
    case colorHSV
    case colorTemperature
    case lightEffect
    case thermostat
    case heatingBoost
    case heatOnDemand
    case hotWater
    case camera
    case motionSensor
    case temperatureSensor
    case humiditySensor
    case motionEvents
    case dingEvents
    case battery
    case connectivity
    case energyMetering
    case contactSensor
    case cameraLight
    case siren
    case deviceSchedule
    case countdownTimer
    case awayMode
}

public enum ThermostatMode: String, Codable, Sendable, CaseIterable {
    case schedule
    case manual
    case heat
    case off
}

public enum HeatingAction: String, Codable, Sendable {
    case heating
    case idle
    case off
    case unknown
}

public enum HotWaterMode: String, Codable, Sendable, CaseIterable {
    case schedule
    case manual
    case off
}

public struct PowerCapability: Hashable, Codable, Sendable {
    public var isWritable: Bool
    public init(isWritable: Bool = true) { self.isWritable = isWritable }
}

public struct BrightnessCapability: Hashable, Codable, Sendable {
    public var minimumPercent: Int
    public var maximumPercent: Int
    public init(minimumPercent: Int = 1, maximumPercent: Int = 100) {
        self.minimumPercent = minimumPercent
        self.maximumPercent = maximumPercent
    }
}

public struct ColorHSVCapability: Hashable, Codable, Sendable {
    public var maximumHueDegrees: Int
    public init(maximumHueDegrees: Int = 360) { self.maximumHueDegrees = maximumHueDegrees }
}

public struct ColorTemperatureCapability: Hashable, Codable, Sendable {
    public var minimumKelvin: Int
    public var maximumKelvin: Int
    public init(minimumKelvin: Int, maximumKelvin: Int) {
        self.minimumKelvin = minimumKelvin
        self.maximumKelvin = maximumKelvin
    }
}

public struct LightEffectCapability: Hashable, Codable, Sendable {
    public var effectIDs: [String]
    public init(effectIDs: [String]) { self.effectIDs = effectIDs }
}

public struct ThermostatCapability: Hashable, Codable, Sendable {
    public var minimumCelsius: Double
    public var maximumCelsius: Double
    public var modes: [ThermostatMode]
    public init(minimumCelsius: Double = 5, maximumCelsius: Double = 32, modes: [ThermostatMode] = [.schedule, .manual, .off]) {
        self.minimumCelsius = minimumCelsius
        self.maximumCelsius = maximumCelsius
        self.modes = modes
    }
}

public struct HeatingBoostCapability: Hashable, Codable, Sendable {
    public var maximumMinutes: Int?
    public var minimumCelsius: Double
    public var maximumCelsius: Double
    public init(maximumMinutes: Int? = nil, minimumCelsius: Double = 5, maximumCelsius: Double = 32) {
        self.maximumMinutes = maximumMinutes
        self.minimumCelsius = minimumCelsius
        self.maximumCelsius = maximumCelsius
    }
}

public struct HeatOnDemandCapability: Hashable, Codable, Sendable {
    public init() {}
}

public struct HotWaterCapability: Hashable, Codable, Sendable {
    public var modes: [HotWaterMode]
    public var supportsBoost: Bool
    public init(modes: [HotWaterMode] = [.schedule, .manual, .off], supportsBoost: Bool = true) {
        self.modes = modes
        self.supportsBoost = supportsBoost
    }
}

public struct CameraCapability: Hashable, Codable, Sendable {
    public var supportsSnapshot: Bool
    public var supportsLiveStream: Bool
    public var supportsRecordingHistory: Bool
    public init(supportsSnapshot: Bool, supportsLiveStream: Bool, supportsRecordingHistory: Bool) {
        self.supportsSnapshot = supportsSnapshot
        self.supportsLiveStream = supportsLiveStream
        self.supportsRecordingHistory = supportsRecordingHistory
    }
}

public struct MotionSensorCapability: Hashable, Codable, Sendable {
    public init() {}
}

public struct TemperatureSensorCapability: Hashable, Codable, Sendable {
    public init() {}
}

public struct HumiditySensorCapability: Hashable, Codable, Sendable {
    public init() {}
}

public struct EventCapability: Hashable, Codable, Sendable {
    public var expiresAfterSeconds: Int?
    public init(expiresAfterSeconds: Int? = nil) { self.expiresAfterSeconds = expiresAfterSeconds }
}

public struct BatteryCapability: Hashable, Codable, Sendable {
    public init() {}
}

public struct ConnectivityCapability: Hashable, Codable, Sendable {
    public init() {}
}

public struct EnergyMeteringCapability: Hashable, Codable, Sendable {
    public var measurementKeys: [String]
    public init(measurementKeys: [String]) { self.measurementKeys = measurementKeys }
}

public struct ContactSensorCapability: Hashable, Codable, Sendable {
    public init() {}
}

public struct CameraLightCapability: Hashable, Codable, Sendable {
    public init() {}
}

public struct SirenCapability: Hashable, Codable, Sendable {
    public init() {}
}

/// Marker capability: the device reports a device-local schedule component.
/// Rules are read and written through `DeviceAutomationControllingAdapter`
/// helpers rather than `DeviceCommand`, because a rule list is richer than a
/// single-value command.
public struct DeviceScheduleCapability: Hashable, Codable, Sendable {
    public init() {}
}

/// Marker capability: the device reports a device-local countdown timer
/// component. Timers are managed through `DeviceAutomationControllingAdapter`.
public struct CountdownTimerCapability: Hashable, Codable, Sendable {
    public init() {}
}

/// Marker capability: the device reports a device-local away-mode (randomised
/// presence simulation) component. Rules are managed through
/// `DeviceAutomationControllingAdapter`.
public struct AwayModeCapability: Hashable, Codable, Sendable {
    public init() {}
}

public enum Capability: Hashable, Codable, Sendable {
    case power(PowerCapability)
    case brightness(BrightnessCapability)
    case colorHSV(ColorHSVCapability)
    case colorTemperature(ColorTemperatureCapability)
    case lightEffect(LightEffectCapability)
    case thermostat(ThermostatCapability)
    case heatingBoost(HeatingBoostCapability)
    case heatOnDemand(HeatOnDemandCapability)
    case hotWater(HotWaterCapability)
    case camera(CameraCapability)
    case motionSensor(MotionSensorCapability)
    case temperatureSensor(TemperatureSensorCapability)
    case humiditySensor(HumiditySensorCapability)
    case motionEvents(EventCapability)
    case dingEvents(EventCapability)
    case battery(BatteryCapability)
    case connectivity(ConnectivityCapability)
    case energyMetering(EnergyMeteringCapability)
    case contactSensor(ContactSensorCapability)
    case cameraLight(CameraLightCapability)
    case siren(SirenCapability)
    case deviceSchedule(DeviceScheduleCapability)
    case countdownTimer(CountdownTimerCapability)
    case awayMode(AwayModeCapability)

    public var kind: CapabilityKind {
        switch self {
        case .power: return .power
        case .brightness: return .brightness
        case .colorHSV: return .colorHSV
        case .colorTemperature: return .colorTemperature
        case .lightEffect: return .lightEffect
        case .thermostat: return .thermostat
        case .heatingBoost: return .heatingBoost
        case .heatOnDemand: return .heatOnDemand
        case .hotWater: return .hotWater
        case .camera: return .camera
        case .motionSensor: return .motionSensor
        case .temperatureSensor: return .temperatureSensor
        case .humiditySensor: return .humiditySensor
        case .motionEvents: return .motionEvents
        case .dingEvents: return .dingEvents
        case .battery: return .battery
        case .connectivity: return .connectivity
        case .energyMetering: return .energyMetering
        case .contactSensor: return .contactSensor
        case .cameraLight: return .cameraLight
        case .siren: return .siren
        case .deviceSchedule: return .deviceSchedule
        case .countdownTimer: return .countdownTimer
        case .awayMode: return .awayMode
        }
    }
}
