import Foundation

/// Adapter-specific access to Hive's account-level holiday mode.
///
/// Holiday mode is intentionally not a device capability or `DeviceCommand`: it is
/// whole-home/account state exposed by Beekeeper's `/holiday-mode` endpoint rather
/// than by a child device node.
public protocol HiveHolidayModeAdapter: IntegrationAdapter {
    func holidayMode() async throws -> HiveHolidayMode
    func scheduleHolidayMode(startsAt: Date, endsAt: Date, temperatureCelsius: Double) async throws
    func cancelHolidayMode() async throws
}

public enum HiveHolidayModeStatus: String, Codable, Hashable, Sendable {
    case off
    case scheduled
    case active
}

public enum HiveHolidayModeValidationError: Error, Equatable, Sendable, CustomStringConvertible {
    case nonFiniteDate
    case unrepresentableDate
    case endNotAfterStart
    case invalidTemperature(Double)

    public var description: String {
        switch self {
        case .nonFiniteDate:
            return "Hive holiday-mode dates must be finite"
        case .unrepresentableDate:
            return "Hive holiday-mode dates must be representable as epoch milliseconds"
        case .endNotAfterStart:
            return "Hive holiday-mode end must be after its start"
        case .invalidTemperature(let temperature):
            return "Hive holiday-mode temperature \(temperature) °C is outside the \(HiveHolidayMode.minimumTemperatureCelsius)...\(HiveHolidayMode.maximumTemperatureCelsius) °C heating range"
        }
    }
}

/// Truthful value snapshot of Hive account-level holiday mode.
///
/// `enabled` and `active` are retained separately because that is what Hive reports.
/// The derived status follows the upstream Pyhass/Home Assistant presentation:
/// active wins over enabled, enabled-but-not-active means scheduled, and neither
/// means off. Optional window/temperature fields can be absent in partial Hive
/// responses; their absence is preserved rather than inventing values.
public struct HiveHolidayMode: Hashable, Codable, Sendable {
    /// Hive's physical heating bounds in canonical Celsius, shared with the existing
    /// Hive thermostat/schedule boundary. The pinned pyhive fixture uses these raw
    /// Celsius bounds; independent Hive client documentation also describes 5–32 °C.
    public static let minimumTemperatureCelsius = 5.0
    public static let maximumTemperatureCelsius = 32.0

    public var enabled: Bool
    public var active: Bool
    public var startsAt: Date?
    public var endsAt: Date?
    public var temperatureCelsius: Double?

    public var status: HiveHolidayModeStatus {
        if active { return .active }
        if enabled { return .scheduled }
        return .off
    }

    public init(
        enabled: Bool,
        active: Bool,
        startsAt: Date? = nil,
        endsAt: Date? = nil,
        temperatureCelsius: Double? = nil
    ) throws {
        if let startsAt {
            guard startsAt.timeIntervalSince1970.isFinite else { throw HiveHolidayModeValidationError.nonFiniteDate }
            guard Self.isRepresentableAsEpochMilliseconds(startsAt) else { throw HiveHolidayModeValidationError.unrepresentableDate }
        }
        if let endsAt {
            guard endsAt.timeIntervalSince1970.isFinite else { throw HiveHolidayModeValidationError.nonFiniteDate }
            guard Self.isRepresentableAsEpochMilliseconds(endsAt) else { throw HiveHolidayModeValidationError.unrepresentableDate }
        }
        if let startsAt, let endsAt, endsAt <= startsAt {
            throw HiveHolidayModeValidationError.endNotAfterStart
        }
        if let temperatureCelsius {
            guard temperatureCelsius.isFinite,
                  temperatureCelsius >= Self.minimumTemperatureCelsius,
                  temperatureCelsius <= Self.maximumTemperatureCelsius else {
                throw HiveHolidayModeValidationError.invalidTemperature(temperatureCelsius)
            }
        }
        self.enabled = enabled
        self.active = active
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.temperatureCelsius = temperatureCelsius
    }

    public static func scheduled(startsAt: Date, endsAt: Date, temperatureCelsius: Double) throws -> HiveHolidayMode {
        try HiveHolidayMode(enabled: true, active: false, startsAt: startsAt, endsAt: endsAt, temperatureCelsius: temperatureCelsius)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            enabled: container.decode(Bool.self, forKey: .enabled),
            active: container.decode(Bool.self, forKey: .active),
            startsAt: container.decodeIfPresent(Date.self, forKey: .startsAt),
            endsAt: container.decodeIfPresent(Date.self, forKey: .endsAt),
            temperatureCelsius: container.decodeIfPresent(Double.self, forKey: .temperatureCelsius)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(active, forKey: .active)
        try container.encodeIfPresent(startsAt, forKey: .startsAt)
        try container.encodeIfPresent(endsAt, forKey: .endsAt)
        try container.encodeIfPresent(temperatureCelsius, forKey: .temperatureCelsius)
    }

    private static func isRepresentableAsEpochMilliseconds(_ date: Date) -> Bool {
        // Int.max is not exactly representable as a Double. Use a conservative
        // lower boundary so conversion to epoch milliseconds can never overflow
        // the 64-bit wire integer used by Swift on supported Apple platforms.
        let milliseconds = date.timeIntervalSince1970 * 1000
        return milliseconds.isFinite && abs(milliseconds) < 9.223372036854775e18
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case active
        case startsAt
        case endsAt
        case temperatureCelsius
    }
}

enum HiveHolidayModeCodec {
    /// Decode the account-level endpoint shape evidenced by MIT-licensed
    /// Pyhass/Pyhive PRs #149/#194. HOMEos implements this clean-room; the upstream
    /// evidence is `GET /1.0/holiday-mode` returning `active`, `enabled`,
    /// epoch-millisecond `start`/`end` and `temperature`.
    static func decode(_ value: JSONValue, temperatureUnit: String) throws -> HiveHolidayMode {
        guard value.objectValue != nil else {
            throw HiveError.invalidResponse("Hive holiday-mode response was not a JSON object")
        }
        guard let enabled = value["enabled"]?.boolValue else {
            throw HiveError.invalidResponse("Hive holiday-mode response is missing boolean enabled")
        }
        guard let active = value["active"]?.boolValue else {
            throw HiveError.invalidResponse("Hive holiday-mode response is missing boolean active")
        }
        let startsAt = try dateValue(value["start"], key: "start")
        let endsAt = try dateValue(value["end"], key: "end")
        var temperatureCelsius: Double?
        if let temperatureValue = value["temperature"], temperatureValue != .null {
            guard let wireTemperature = temperatureValue.doubleValue, wireTemperature.isFinite else {
                throw HiveError.invalidResponse("Hive holiday-mode temperature was not numeric")
            }
            temperatureCelsius = HiveDeviceMapper.hiveTemperatureToCelsius(wireTemperature, unit: temperatureUnit)
        }
        return try HiveHolidayMode(
            enabled: enabled,
            active: active,
            startsAt: startsAt,
            endsAt: endsAt,
            temperatureCelsius: temperatureCelsius
        )
    }

    static func epochMilliseconds(for date: Date) -> Int {
        // Match upstream pyhive's `int(timestamp * 1000)` conversion. For normal
        // positive Unix timestamps this is a floor/truncation to millisecond precision.
        Int((date.timeIntervalSince1970 * 1000).rounded(.towardZero))
    }

    static func celsiusToHiveWireTemperature(_ celsius: Double, unit: String) -> Double {
        // Match the existing Hive schedule/thermostat boundary: canonical Celsius in
        // HomeCore, account-labelled wire units outside it, and at most centi-degree
        // precision in JSON writes.
        let wire = HiveDeviceMapper.celsiusToHiveTemperature(celsius, unit: unit)
        return (wire * 100).rounded() / 100
    }

    private static func dateValue(_ value: JSONValue?, key: String) throws -> Date? {
        guard let value, value != .null else { return nil }
        guard let milliseconds = value.intValue else {
            throw HiveError.invalidResponse("Hive holiday-mode \(key) was not an epoch-millisecond integer")
        }
        return Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }
}
