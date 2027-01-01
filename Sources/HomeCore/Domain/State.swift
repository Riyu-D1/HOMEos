import Foundation

public struct StateKey: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public var description: String { rawValue }

    public static let power: StateKey = "power"
    public static let brightnessPercent: StateKey = "brightnessPercent"
    public static let hueDegrees: StateKey = "hueDegrees"
    public static let saturationPercent: StateKey = "saturationPercent"
    public static let colorTemperatureKelvin: StateKey = "colorTemperatureKelvin"
    public static let temperatureCelsius: StateKey = "temperatureCelsius"
    public static let targetTemperatureCelsius: StateKey = "targetTemperatureCelsius"
    public static let thermostatMode: StateKey = "thermostatMode"
    public static let heatingAction: StateKey = "heatingAction"
    public static let boostRemainingMinutes: StateKey = "boostRemainingMinutes"
    public static let heatOnDemandEnabled: StateKey = "heatOnDemandEnabled"
    public static let hotWaterMode: StateKey = "hotWaterMode"
    public static let batteryPercent: StateKey = "batteryPercent"
    public static let online: StateKey = "online"
    public static let signalStrength: StateKey = "signalStrength"
    public static let energyWatts: StateKey = "energyWatts"
    public static let todayEnergyKWh: StateKey = "todayEnergyKWh"
    public static let monthEnergyKWh: StateKey = "monthEnergyKWh"
    public static let motionDetected: StateKey = "motionDetected"
    public static let contactOpen: StateKey = "contactOpen"
    public static let humidityPercent: StateKey = "humidityPercent"
    public static let batteryLow: StateKey = "batteryLow"
    public static let lightEffectID: StateKey = "lightEffectID"
    public static let cameraLightOn: StateKey = "cameraLightOn"
    public static let sirenActive: StateKey = "sirenActive"
}

public enum StateValue: Hashable, Codable, Sendable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case null

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var intValue: Int? {
        if case .int(let value) = self { return value }
        return nil
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let value): return value
        case .int(let value): return Double(value)
        default: return nil
        }
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}

public struct DeviceState: Hashable, Codable, Sendable {
    public var values: [StateKey: StateValue]
    /// When the state values last actually changed.
    public var updatedAt: Date
    /// When the source last confirmed the values, even if unchanged.
    /// Optional so persisted snapshots written before this field decode cleanly.
    public var observedAt: Date?
    public var isReachable: Bool
    public var isStale: Bool
    public var source: String?

    public init(values: [StateKey: StateValue] = [:], updatedAt: Date = Date(), isReachable: Bool = true, isStale: Bool = false, source: String? = nil, observedAt: Date? = nil) {
        self.values = values
        self.updatedAt = updatedAt
        self.observedAt = observedAt
        self.isReachable = isReachable
        self.isStale = isStale
        self.source = source
    }

    public subscript(_ key: StateKey) -> StateValue? {
        get { values[key] }
        set { values[key] = newValue }
    }
}
