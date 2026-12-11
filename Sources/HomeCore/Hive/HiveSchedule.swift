import Foundation

public protocol HiveSchedulingAdapter: IntegrationAdapter {
    func heatingSchedule(deviceID: DeviceID) async throws -> HiveWeeklySchedule
    func hotWaterSchedule(deviceID: DeviceID) async throws -> HiveWeeklySchedule
    func replaceHeatingSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule) async throws
    func replaceHotWaterSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule) async throws
}

public enum HiveScheduleDay: String, Codable, CaseIterable, Sendable {
    case monday
    case tuesday
    case wednesday
    case thursday
    case friday
    case saturday
    case sunday
}

public enum HiveScheduleKind: String, Codable, Sendable {
    case heating
    case hotWater
}

public enum HiveScheduleValue: Hashable, Codable, Sendable {
    case heating(targetCelsius: Double)
    case hotWater(isOn: Bool)
}

public struct HiveScheduleSlot: Hashable, Codable, Sendable {
    public var startMinute: Int
    public var value: HiveScheduleValue

    public init(startMinute: Int, value: HiveScheduleValue) {
        self.startMinute = startMinute
        self.value = value
    }
}

public enum HiveScheduleValidationError: Error, Equatable, Sendable, CustomStringConvertible {
    case missingDay(HiveScheduleDay)
    case emptyDay(HiveScheduleDay)
    case invalidStartMinute(HiveScheduleDay, Int)
    case duplicateStartMinute(HiveScheduleDay, Int)
    case mismatchedValueKind(HiveScheduleDay, Int)
    case wrongScheduleKind(expected: HiveScheduleKind, actual: HiveScheduleKind)
    case invalidTargetTemperature(HiveScheduleDay, Int)

    public var description: String {
        switch self {
        case .missingDay(let day): return "Hive schedule is missing \(day.rawValue)"
        case .emptyDay(let day): return "Hive schedule has no slots for \(day.rawValue)"
        case .invalidStartMinute(let day, let minute): return "Hive schedule slot for \(day.rawValue) starts at invalid minute \(minute)"
        case .duplicateStartMinute(let day, let minute): return "Hive schedule has duplicate \(day.rawValue) slots at minute \(minute)"
        case .mismatchedValueKind(let day, let minute): return "Hive schedule slot for \(day.rawValue) at minute \(minute) has the wrong value type"
        case .wrongScheduleKind(let expected, let actual): return "Expected a \(expected.rawValue) Hive schedule, got \(actual.rawValue)"
        case .invalidTargetTemperature(let day, let minute): return "Hive heating schedule slot for \(day.rawValue) at minute \(minute) has an invalid target temperature"
        }
    }
}

public struct HiveWeeklySchedule: Hashable, Codable, Sendable {
    public var kind: HiveScheduleKind
    public var timeZoneIdentifier: String
    public var monday: [HiveScheduleSlot]
    public var tuesday: [HiveScheduleSlot]
    public var wednesday: [HiveScheduleSlot]
    public var thursday: [HiveScheduleSlot]
    public var friday: [HiveScheduleSlot]
    public var saturday: [HiveScheduleSlot]
    public var sunday: [HiveScheduleSlot]

    public var days: [HiveScheduleDay: [HiveScheduleSlot]] {
        [
            .monday: monday,
            .tuesday: tuesday,
            .wednesday: wednesday,
            .thursday: thursday,
            .friday: friday,
            .saturday: saturday,
            .sunday: sunday
        ]
    }

    public init(kind: HiveScheduleKind, timeZoneIdentifier: String, days: [HiveScheduleDay: [HiveScheduleSlot]]) throws {
        let normalized = try Self.normalizedDays(days, kind: kind)
        self.kind = kind
        self.timeZoneIdentifier = timeZoneIdentifier
        self.monday = normalized[.monday] ?? []
        self.tuesday = normalized[.tuesday] ?? []
        self.wednesday = normalized[.wednesday] ?? []
        self.thursday = normalized[.thursday] ?? []
        self.friday = normalized[.friday] ?? []
        self.saturday = normalized[.saturday] ?? []
        self.sunday = normalized[.sunday] ?? []
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(HiveScheduleKind.self, forKey: .kind)
        let timeZoneIdentifier = try container.decode(String.self, forKey: .timeZoneIdentifier)
        var days: [HiveScheduleDay: [HiveScheduleSlot]] = [:]
        if let slots = try container.decodeIfPresent([HiveScheduleSlot].self, forKey: .monday) { days[.monday] = slots }
        if let slots = try container.decodeIfPresent([HiveScheduleSlot].self, forKey: .tuesday) { days[.tuesday] = slots }
        if let slots = try container.decodeIfPresent([HiveScheduleSlot].self, forKey: .wednesday) { days[.wednesday] = slots }
        if let slots = try container.decodeIfPresent([HiveScheduleSlot].self, forKey: .thursday) { days[.thursday] = slots }
        if let slots = try container.decodeIfPresent([HiveScheduleSlot].self, forKey: .friday) { days[.friday] = slots }
        if let slots = try container.decodeIfPresent([HiveScheduleSlot].self, forKey: .saturday) { days[.saturday] = slots }
        if let slots = try container.decodeIfPresent([HiveScheduleSlot].self, forKey: .sunday) { days[.sunday] = slots }
        try self.init(kind: kind, timeZoneIdentifier: timeZoneIdentifier, days: days)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(timeZoneIdentifier, forKey: .timeZoneIdentifier)
        try container.encode(monday, forKey: .monday)
        try container.encode(tuesday, forKey: .tuesday)
        try container.encode(wednesday, forKey: .wednesday)
        try container.encode(thursday, forKey: .thursday)
        try container.encode(friday, forKey: .friday)
        try container.encode(saturday, forKey: .saturday)
        try container.encode(sunday, forKey: .sunday)
    }

    public func validated() throws -> HiveWeeklySchedule {
        try HiveWeeklySchedule(kind: kind, timeZoneIdentifier: timeZoneIdentifier, days: days)
    }

    static func normalizedDays(_ days: [HiveScheduleDay: [HiveScheduleSlot]], kind: HiveScheduleKind) throws -> [HiveScheduleDay: [HiveScheduleSlot]] {
        var normalized: [HiveScheduleDay: [HiveScheduleSlot]] = [:]
        for day in HiveScheduleDay.allCases {
            guard let slots = days[day] else { throw HiveScheduleValidationError.missingDay(day) }
            guard !slots.isEmpty else { throw HiveScheduleValidationError.emptyDay(day) }
            var seenStarts: Set<Int> = []
            for slot in slots {
                guard slot.startMinute >= 0 && slot.startMinute < 1_440 else {
                    throw HiveScheduleValidationError.invalidStartMinute(day, slot.startMinute)
                }
                guard seenStarts.insert(slot.startMinute).inserted else {
                    throw HiveScheduleValidationError.duplicateStartMinute(day, slot.startMinute)
                }
                switch (kind, slot.value) {
                case (.heating, .heating(let targetCelsius)):
                    guard targetCelsius.isFinite else {
                        throw HiveScheduleValidationError.invalidTargetTemperature(day, slot.startMinute)
                    }
                case (.hotWater, .hotWater):
                    break
                default:
                    throw HiveScheduleValidationError.mismatchedValueKind(day, slot.startMinute)
                }
            }
            normalized[day] = slots.sorted { $0.startMinute < $1.startMinute }
        }
        return normalized
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case timeZoneIdentifier
        case monday
        case tuesday
        case wednesday
        case thursday
        case friday
        case saturday
        case sunday
    }
}

enum HiveScheduleCodec {
    static func decode(product: JSONValue, kind: HiveScheduleKind, temperatureUnit: String, timeZoneIdentifier: String) throws -> HiveWeeklySchedule {
        guard let schedule = product["state"]?["schedule"]?.objectValue, !schedule.isEmpty else {
            throw HomeCoreError.unsupported("Hive product does not expose a \(kind.rawValue) schedule")
        }
        var days: [HiveScheduleDay: [HiveScheduleSlot]] = [:]
        for day in HiveScheduleDay.allCases {
            guard let rawSlots = schedule[day.rawValue]?.arrayValue else {
                throw HiveError.invalidResponse("Hive schedule is missing \(day.rawValue)")
            }
            days[day] = try rawSlots.map { slot in
                guard let start = slot["start"]?.intValue,
                      let value = slot["value"]?.objectValue else {
                    throw HiveError.invalidResponse("Hive schedule slot is malformed")
                }
                switch kind {
                case .heating:
                    guard let target = value["target"]?.doubleValue else {
                        throw HiveError.invalidResponse("Hive heating schedule slot is missing target")
                    }
                    return HiveScheduleSlot(startMinute: start, value: .heating(targetCelsius: roundTemperature(temperatureToCelsius(target, unit: temperatureUnit))))
                case .hotWater:
                    guard let status = value["status"]?.stringValue else {
                        throw HiveError.invalidResponse("Hive hot-water schedule slot is missing status")
                    }
                    switch status {
                    case "ON": return HiveScheduleSlot(startMinute: start, value: .hotWater(isOn: true))
                    case "OFF": return HiveScheduleSlot(startMinute: start, value: .hotWater(isOn: false))
                    default: throw HiveError.invalidResponse("Hive hot-water schedule slot has unsupported status \(status)")
                    }
                }
            }
        }
        return try HiveWeeklySchedule(kind: kind, timeZoneIdentifier: timeZoneIdentifier, days: days)
    }

    static func normalizedWireObject(product: JSONValue, kind: HiveScheduleKind) throws -> JSONValue {
        guard let schedule = product["state"]?["schedule"]?.objectValue, !schedule.isEmpty else {
            throw HiveError.invalidResponse("Hive schedule is missing")
        }
        var object: [String: JSONValue] = [:]
        for day in HiveScheduleDay.allCases {
            guard let rawSlots = schedule[day.rawValue]?.arrayValue else {
                throw HiveError.invalidResponse("Hive schedule is missing \(day.rawValue)")
            }
            guard !rawSlots.isEmpty else {
                throw HiveScheduleValidationError.emptyDay(day)
            }
            var seenStarts: Set<Int> = []
            let slots = try rawSlots.map { slot -> JSONValue in
                guard let start = slot["start"]?.intValue,
                      let valueObject = slot["value"]?.objectValue else {
                    throw HiveError.invalidResponse("Hive schedule slot is malformed")
                }
                guard start >= 0 && start < 1_440 else {
                    throw HiveScheduleValidationError.invalidStartMinute(day, start)
                }
                guard seenStarts.insert(start).inserted else {
                    throw HiveScheduleValidationError.duplicateStartMinute(day, start)
                }
                let value: JSONValue
                switch kind {
                case .heating:
                    guard let target = valueObject["target"]?.doubleValue else {
                        throw HiveError.invalidResponse("Hive heating schedule slot is missing target")
                    }
                    value = .object(["target": .number(target)])
                case .hotWater:
                    guard let status = valueObject["status"]?.stringValue, status == "ON" || status == "OFF" else {
                        throw HiveError.invalidResponse("Hive hot-water schedule slot is missing or has unsupported status")
                    }
                    value = .object(["status": .string(status)])
                }
                return .object([
                    "start": .number(Double(start)),
                    "value": value
                ])
            }
            object[day.rawValue] = .array(slots.sorted { ($0["start"]?.intValue ?? 0) < ($1["start"]?.intValue ?? 0) })
        }
        return .object(object)
    }

    static func wireObject(schedule: HiveWeeklySchedule, temperatureUnit: String) throws -> JSONValue {
        let normalized = try schedule.validated()
        var object: [String: JSONValue] = [:]
        for day in HiveScheduleDay.allCases {
            guard let slots = normalized.days[day] else {
                throw HiveError.invalidResponse("Hive schedule is missing \(day.rawValue)")
            }
            object[day.rawValue] = .array(slots.map { slot in
                let value: JSONValue
                switch slot.value {
                case .heating(let targetCelsius):
                    value = .object(["target": .number(roundWireTemperature(HiveDeviceMapper.celsiusToHiveTemperature(targetCelsius, unit: temperatureUnit)))])
                case .hotWater(let isOn):
                    value = .object(["status": .string(isOn ? "ON" : "OFF")])
                }
                return .object([
                    "start": .number(Double(slot.startMinute)),
                    "value": value
                ])
            })
        }
        return .object(object)
    }

    private static func temperatureToCelsius(_ value: Double, unit: String) -> Double {
        unit.uppercased() == "F" ? (value - 32) * 5 / 9 : value
    }

    private static func roundTemperature(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    private static func roundWireTemperature(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }
}
