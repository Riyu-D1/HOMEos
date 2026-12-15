import Foundation

/// Weekdays used by device-local recurring automation rules. The wire format
/// used by Tapo stores Sunday in bit 0 and Saturday in bit 6.
public struct WeekdaySet: Hashable, Codable, Sendable {
    public private(set) var bits: Int

    public init(bits: Int) {
        self.bits = bits & 0x7f
    }

    public static let none = WeekdaySet(bits: 0)
    public static let sunday = WeekdaySet(bits: 1 << 0)
    public static let monday = WeekdaySet(bits: 1 << 1)
    public static let tuesday = WeekdaySet(bits: 1 << 2)
    public static let wednesday = WeekdaySet(bits: 1 << 3)
    public static let thursday = WeekdaySet(bits: 1 << 4)
    public static let friday = WeekdaySet(bits: 1 << 5)
    public static let saturday = WeekdaySet(bits: 1 << 6)
    public static let weekdays = WeekdaySet(bits: WeekdaySet.monday.bits | WeekdaySet.tuesday.bits | WeekdaySet.wednesday.bits | WeekdaySet.thursday.bits | WeekdaySet.friday.bits)
    public static let weekend = WeekdaySet(bits: WeekdaySet.sunday.bits | WeekdaySet.saturday.bits)
    public static let everyDay = WeekdaySet(bits: 0x7f)

    public var isEmpty: Bool { bits == 0 }

    public func contains(_ day: WeekdaySet) -> Bool {
        bits & day.bits == day.bits
    }

    public func union(_ other: WeekdaySet) -> WeekdaySet {
        WeekdaySet(bits: bits | other.bits)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(bits: try container.decode(Int.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(bits)
    }
}

/// A time at which a device-local automation rule starts or ends. Times are
/// evaluated by the device in its own configured timezone. Sunrise/sunset
/// offsets are minutes relative to the solar event; negative values are before
/// the event.
public enum DeviceAutomationTime: Hashable, Codable, Sendable {
    case clock(hour: Int, minute: Int)
    case sunrise(offsetMinutes: Int)
    case sunset(offsetMinutes: Int)
    /// A rule read from a device whose time type is newer or otherwise outside
    /// the implemented model. It can be displayed honestly but cannot be
    /// edited and written back as if it were understood.
    case unsupported(kind: String, minuteOfDay: Int?, offsetMinutes: Int?)

    public static let maximumSolarOffsetMinutes = 360

    public func validate() throws {
        switch self {
        case .clock(let hour, let minute):
            guard hour >= 0 && hour <= 23 else {
                throw CommandValidationError.invalidValue("Automation hour must be 0...23")
            }
            guard minute >= 0 && minute <= 59 else {
                throw CommandValidationError.invalidValue("Automation minute must be 0...59")
            }
        case .sunrise(let offset), .sunset(let offset):
            guard offset >= -Self.maximumSolarOffsetMinutes && offset <= Self.maximumSolarOffsetMinutes else {
                throw CommandValidationError.invalidValue("Sunrise/sunset offset must be within ±\(Self.maximumSolarOffsetMinutes) minutes")
            }
        case .unsupported(let kind, _, _):
            throw CommandValidationError.invalidValue("Unsupported automation time type \(kind)")
        }
    }
}

/// A device-local schedule rule. `desiredStates` is deliberately a JSON object
/// rather than only a power boolean: plugs usually use `on`, while bulbs and
/// strips can also target brightness, colour temperature or colour state on
/// newer firmware. Unknown fields read from the device are preserved in
/// `additionalFields` so an edit does not silently discard newer firmware data.
public struct DeviceScheduleRule: Hashable, Codable, Sendable {
    public var id: String?
    public var isEnabled: Bool
    public var time: DeviceAutomationTime
    /// Nil means a one-shot rule. A non-nil value is the weekly repeat set.
    public var repeatDays: WeekdaySet?
    public var desiredStates: [String: JSONValue]
    public var additionalFields: [String: JSONValue]

    public init(
        id: String? = nil,
        isEnabled: Bool = true,
        time: DeviceAutomationTime,
        repeatDays: WeekdaySet? = nil,
        desiredStates: [String: JSONValue],
        additionalFields: [String: JSONValue] = [:]
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.time = time
        self.repeatDays = repeatDays
        self.desiredStates = desiredStates
        self.additionalFields = additionalFields
    }

    public func validate() throws {
        try time.validate()
        if let repeatDays, repeatDays.isEmpty {
            throw CommandValidationError.invalidValue("A repeating schedule rule must include at least one weekday")
        }
        guard !desiredStates.isEmpty else {
            throw CommandValidationError.invalidValue("A schedule rule must include desired device states")
        }
    }
}

public struct DeviceScheduleRuleList: Hashable, Codable, Sendable {
    public var isEnabled: Bool?
    public var maximumRules: Int?
    public var rules: [DeviceScheduleRule]

    public init(isEnabled: Bool? = nil, maximumRules: Int? = nil, rules: [DeviceScheduleRule] = []) {
        self.isEnabled = isEnabled
        self.maximumRules = maximumRules
        self.rules = rules
    }
}

public struct DeviceCountdownRule: Hashable, Codable, Sendable {
    public var id: String?
    public var isEnabled: Bool
    public var delaySeconds: Int
    public var remainingSeconds: Int
    public var desiredStates: [String: JSONValue]
    public var additionalFields: [String: JSONValue]

    public init(
        id: String? = nil,
        isEnabled: Bool = true,
        delaySeconds: Int,
        remainingSeconds: Int = 0,
        desiredStates: [String: JSONValue],
        additionalFields: [String: JSONValue] = [:]
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.delaySeconds = delaySeconds
        self.remainingSeconds = remainingSeconds
        self.desiredStates = desiredStates
        self.additionalFields = additionalFields
    }

    public func validate(maximumDelaySeconds: Int? = nil) throws {
        guard delaySeconds > 0 else {
            throw CommandValidationError.invalidValue("Timer delay must be positive")
        }
        if let maximumDelaySeconds {
            guard delaySeconds <= maximumDelaySeconds else {
                throw CommandValidationError.invalidValue("Timer delay must be no more than \(maximumDelaySeconds) seconds")
            }
        }
        guard remainingSeconds >= 0 else {
            throw CommandValidationError.invalidValue("Timer remaining time cannot be negative")
        }
        guard !desiredStates.isEmpty else {
            throw CommandValidationError.invalidValue("A timer must include desired device states")
        }
    }
}

public struct DeviceCountdownRuleList: Hashable, Codable, Sendable {
    public var isEnabled: Bool?
    public var maximumRules: Int?
    public var rules: [DeviceCountdownRule]

    public init(isEnabled: Bool? = nil, maximumRules: Int? = nil, rules: [DeviceCountdownRule] = []) {
        self.isEnabled = isEnabled
        self.maximumRules = maximumRules
        self.rules = rules
    }
}

/// One away-mode window. During the window the device randomly changes state
/// according to firmware behaviour; `frequency` is the device/app-controlled
/// randomisation parameter and is preserved without inventing stronger
/// semantics for it.
public struct DeviceAwayModeRule: Hashable, Codable, Sendable {
    public var id: String?
    public var isEnabled: Bool
    public var startTime: DeviceAutomationTime
    public var endTime: DeviceAutomationTime
    public var repeatDays: WeekdaySet?
    public var frequency: Int?
    public var additionalFields: [String: JSONValue]

    public init(
        id: String? = nil,
        isEnabled: Bool = true,
        startTime: DeviceAutomationTime,
        endTime: DeviceAutomationTime,
        repeatDays: WeekdaySet? = nil,
        frequency: Int? = nil,
        additionalFields: [String: JSONValue] = [:]
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.startTime = startTime
        self.endTime = endTime
        self.repeatDays = repeatDays
        self.frequency = frequency
        self.additionalFields = additionalFields
    }

    public func validate() throws {
        try startTime.validate()
        try endTime.validate()
        if let repeatDays, repeatDays.isEmpty {
            throw CommandValidationError.invalidValue("A repeating away-mode rule must include at least one weekday")
        }
        if let frequency {
            guard frequency > 0 else {
                throw CommandValidationError.invalidValue("Away-mode frequency must be positive")
            }
        }
    }
}

public struct DeviceAwayModeRuleList: Hashable, Codable, Sendable {
    public var isEnabled: Bool?
    public var maximumRules: Int?
    public var rules: [DeviceAwayModeRule]

    public init(isEnabled: Bool? = nil, maximumRules: Int? = nil, rules: [DeviceAwayModeRule] = []) {
        self.isEnabled = isEnabled
        self.maximumRules = maximumRules
        self.rules = rules
    }
}

/// Snapshot of the device-local automation surfaces a device reported. Each
/// section is optional because plugs, bulbs, hubs and child devices expose
/// different components.
public struct DeviceAutomationSnapshot: Hashable, Codable, Sendable {
    public var schedule: DeviceScheduleRuleList?
    public var countdown: DeviceCountdownRuleList?
    public var awayMode: DeviceAwayModeRuleList?

    public init(
        schedule: DeviceScheduleRuleList? = nil,
        countdown: DeviceCountdownRuleList? = nil,
        awayMode: DeviceAwayModeRuleList? = nil
    ) {
        self.schedule = schedule
        self.countdown = countdown
        self.awayMode = awayMode
    }
}
