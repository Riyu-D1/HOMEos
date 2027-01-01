import Foundation

public protocol HiveSchedulingAdapter: IntegrationAdapter {
    /// Explicitly refresh the whole-home product payload used as schedule truth.
    /// Schedule reads are adapter-specific values rather than continuously
    /// polled capability state, so destructive schedule UI must be able to
    /// bypass the adapter's ordinary short-interval poll coalescing.
    @discardableResult
    func refreshScheduleData() async throws -> [Device]
    func heatingSchedule(deviceID: DeviceID) async throws -> HiveWeeklySchedule
    func hotWaterSchedule(deviceID: DeviceID) async throws -> HiveWeeklySchedule
    /// Replace the whole week and return the device snapshot observed by the
    /// required post-write verification refresh. Callers that present current
    /// mode/range context must not reuse a pre-edit snapshot after the write.
    @discardableResult
    func replaceHeatingSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule) async throws -> Device
    /// Hot-water replacement is an independent value path with the same
    /// post-write verification-context return contract as heating.
    @discardableResult
    func replaceHotWaterSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule) async throws -> Device
    /// Guarded replacement: carries the normalized week the user started
    /// editing from and rejects the write if Hive's current week differs.
    @discardableResult
    func replaceHeatingSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule, expectedOriginal: HiveWeeklySchedule) async throws -> Device
    @discardableResult
    func replaceHotWaterSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule, expectedOriginal: HiveWeeklySchedule) async throws -> Device
}

public extension HiveSchedulingAdapter {
    /// Adapters that do not implement conflict detection fall back to the
    /// unguarded replacement path.
    func replaceHeatingSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule, expectedOriginal: HiveWeeklySchedule) async throws -> Device {
        try await replaceHeatingSchedule(deviceID: deviceID, with: schedule)
    }

    func replaceHotWaterSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule, expectedOriginal: HiveWeeklySchedule) async throws -> Device {
        try await replaceHotWaterSchedule(deviceID: deviceID, with: schedule)
    }
}

/// Thrown before any write when Hive's schedule no longer matches the week
/// that was loaded into the editor.
public struct HiveScheduleConflictError: Error, Equatable, Sendable, CustomStringConvertible {
    public init() {}

    public var description: String {
        "Hive schedule changed since editing began"
    }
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

public struct HiveScheduleOccurrence: Hashable, Codable, Sendable {
    public var day: HiveScheduleDay
    public var slot: HiveScheduleSlot
    public var startsAt: Date
    public var endsAt: Date

    public init(day: HiveScheduleDay, slot: HiveScheduleSlot, startsAt: Date, endsAt: Date) {
        self.day = day
        self.slot = slot
        self.startsAt = startsAt
        self.endsAt = endsAt
    }
}

public struct HiveScheduleNowNextLater: Hashable, Codable, Sendable {
    public var now: HiveScheduleOccurrence
    public var next: HiveScheduleOccurrence
    public var later: HiveScheduleOccurrence

    public init(now: HiveScheduleOccurrence, next: HiveScheduleOccurrence, later: HiveScheduleOccurrence) {
        self.now = now
        self.next = next
        self.later = later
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

    public func nowNextLater(at date: Date = Date()) -> HiveScheduleNowNextLater? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        let orderedDays = HiveScheduleDay.allCases
        let todayIndex = (calendar.component(.weekday, from: date) + 5) % 7
        let startOfToday = calendar.startOfDay(for: date)
        var occurrences: [(day: HiveScheduleDay, slot: HiveScheduleSlot, startsAt: Date, exactLocalTime: Bool)] = []

        // Materialize nearby wall-clock occurrences directly; adding whole weeks can reorder instants across clock changes.
        for dayOffset in -8...8 {
            let day = orderedDays[((todayIndex + dayOffset) % 7 + 7) % 7]
            guard let slots = days[day],
                  let dayStart = calendar.date(byAdding: .day, value: dayOffset, to: startOfToday) else { continue }
            for slot in slots {
                var components = calendar.dateComponents([.year, .month, .day], from: dayStart)
                components.hour = slot.startMinute / 60
                components.minute = slot.startMinute % 60
                components.second = 0
                guard let startsAt = calendar.date(from: components) else { continue }
                let resolved = calendar.dateComponents([.hour, .minute], from: startsAt)
                let exactLocalTime = resolved.hour == slot.startMinute / 60 && resolved.minute == slot.startMinute % 60
                occurrences.append((day, slot, startsAt, exactLocalTime))
            }
        }

        occurrences.sort { lhs, rhs in
            if lhs.startsAt != rhs.startsAt { return lhs.startsAt < rhs.startsAt }
            if lhs.exactLocalTime != rhs.exactLocalTime { return !lhs.exactLocalTime && rhs.exactLocalTime }
            return lhs.slot.startMinute < rhs.slot.startMinute
        }
        // A nonexistent spring-forward minute can resolve onto a real slot; keep the exact slot rather than a zero-length duplicate.
        var uniqueOccurrences: [(day: HiveScheduleDay, slot: HiveScheduleSlot, startsAt: Date, exactLocalTime: Bool)] = []
        for occurrence in occurrences {
            if let last = uniqueOccurrences.last, last.startsAt == occurrence.startsAt {
                uniqueOccurrences[uniqueOccurrences.count - 1] = occurrence
            } else {
                uniqueOccurrences.append(occurrence)
            }
        }

        guard let nowIndex = uniqueOccurrences.lastIndex(where: { $0.startsAt <= date }),
              nowIndex + 3 < uniqueOccurrences.count else {
            return nil
        }
        let now = uniqueOccurrences[nowIndex]
        let next = uniqueOccurrences[nowIndex + 1]
        let later = uniqueOccurrences[nowIndex + 2]
        let laterEnd = uniqueOccurrences[nowIndex + 3].startsAt
        return HiveScheduleNowNextLater(
            now: HiveScheduleOccurrence(day: now.day, slot: now.slot, startsAt: now.startsAt, endsAt: next.startsAt),
            next: HiveScheduleOccurrence(day: next.day, slot: next.slot, startsAt: next.startsAt, endsAt: later.startsAt),
            later: HiveScheduleOccurrence(day: later.day, slot: later.slot, startsAt: later.startsAt, endsAt: laterEnd)
        )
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
                    return HiveScheduleSlot(startMinute: start, value: .heating(targetCelsius: temperatureToCelsius(target, unit: temperatureUnit)))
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

    private static func roundWireTemperature(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }
}
