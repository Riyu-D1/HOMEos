import Foundation

/// Wire conversion for Tapo SMART device-local schedule, countdown and
/// away-mode rules. Schedule and countdown shapes follow the reverse-engineered
/// SMART protocol evidence used by the tapo Rust client and python-kasa
/// fixtures. Away-mode reading uses the observed fixture shape; away-mode write
/// payloads deliberately mirror that same rule shape, but remain subject to
/// live validation because currently published open-source clients document the
/// endpoints without documenting successful write payloads. Unknown fields are
/// retained when reading so editing a rule does not silently drop state
/// introduced by newer firmware.
enum TapoAutomationMapper {
    // MARK: - Schedule

    private static let knownScheduleKeys: Set<String> = [
        "id", "enable", "year", "month", "day", "time_offset", "week_day",
        "s_min", "e_min", "s_type", "e_type", "e_action", "mode",
        "desired_states", "s_action"
    ]

    static func scheduleList(from response: JSONValue?) -> DeviceScheduleRuleList? {
        guard let response else { return nil }
        let rules = response["rule_list"]?.arrayValue?.compactMap(scheduleRule(from:)) ?? []
        return DeviceScheduleRuleList(
            isEnabled: bool(response["enable"]),
            maximumRules: response["schedule_rule_max_count"]?.intValue,
            rules: rules
        )
    }

    static func scheduleRule(from value: JSONValue) -> DeviceScheduleRule? {
        guard let object = value.objectValue else { return nil }
        let time = automationTime(
            kind: string(object["s_type"]) ?? "normal",
            minuteOfDay: object["s_min"]?.intValue,
            offsetMinutes: object["time_offset"]?.intValue
        )
        let repeatDays: WeekdaySet? = string(object["mode"]) == "repeat"
            ? WeekdaySet(bits: object["week_day"]?.intValue ?? 0)
            : nil
        var desiredStates = object["desired_states"]?.objectValue ?? [:]
        if desiredStates.isEmpty, let action = string(object["s_action"]) {
            if action == "on" { desiredStates["on"] = .bool(true) }
            if action == "off" { desiredStates["on"] = .bool(false) }
        }
        return DeviceScheduleRule(
            id: string(object["id"]),
            isEnabled: bool(object["enable"]) ?? false,
            time: time,
            repeatDays: repeatDays,
            desiredStates: desiredStates,
            additionalFields: object.filter { !knownScheduleKeys.contains($0.key) }
        )
    }

    static func wireScheduleRule(_ rule: DeviceScheduleRule, includeID: Bool) -> JSONValue {
        var object = rule.additionalFields
        for key in knownScheduleKeys {
            object.removeValue(forKey: key)
        }
        if includeID, let id = rule.id {
            object["id"] = .string(id)
        }
        object["enable"] = .bool(rule.isEnabled)
        object["year"] = .number(1970)
        object["month"] = .number(1)
        object["day"] = .number(1)

        let fields = timeFields(rule.time, minuteKey: "s_min", offsetKey: "time_offset", typeKey: "s_type")
        object.merge(fields) { _, new in new }
        object["e_min"] = .number(0)
        object["e_type"] = .string("normal")
        object["e_action"] = .string("none")
        if let repeatDays = rule.repeatDays {
            object["mode"] = .string("repeat")
            object["week_day"] = .number(Double(repeatDays.bits))
        } else {
            object["mode"] = .string("once")
            object["week_day"] = .number(0)
        }
        object["desired_states"] = .object(rule.desiredStates)
        return .object(object)
    }

    static func removeScheduleRulesParameters(ids: [String]?) -> JSONValue {
        guard let ids, !ids.isEmpty else {
            return .object(["remove_all": .bool(true)])
        }
        return .object([
            "remove_all": .bool(false),
            "rule_list": .array(ids.map { .object(["id": .string($0)]) })
        ])
    }

    static func setScheduleEnabledParameters(_ enabled: Bool) -> JSONValue {
        .object(["enable": .bool(enabled)])
    }

    // MARK: - Countdown timer

    private static let knownCountdownKeys: Set<String> = [
        "id", "enable", "delay", "remain", "desired_states", "action"
    ]

    static func countdownList(from response: JSONValue?) -> DeviceCountdownRuleList? {
        guard let response else { return nil }
        let rules = response["rule_list"]?.arrayValue?.compactMap(countdownRule(from:)) ?? []
        return DeviceCountdownRuleList(
            isEnabled: bool(response["enable"]),
            maximumRules: response["countdown_rule_max_count"]?.intValue,
            rules: rules
        )
    }

    static func countdownRule(from value: JSONValue) -> DeviceCountdownRule? {
        guard let object = value.objectValue else { return nil }
        var desiredStates = object["desired_states"]?.objectValue ?? [:]
        if desiredStates.isEmpty, let action = string(object["action"]) {
            if action == "on" { desiredStates["on"] = .bool(true) }
            if action == "off" { desiredStates["on"] = .bool(false) }
        }
        return DeviceCountdownRule(
            id: string(object["id"]),
            isEnabled: bool(object["enable"]) ?? false,
            delaySeconds: object["delay"]?.intValue ?? 0,
            remainingSeconds: object["remain"]?.intValue ?? 0,
            desiredStates: desiredStates,
            additionalFields: object.filter { !knownCountdownKeys.contains($0.key) }
        )
    }

    static func wireCountdownRule(
        id: String? = nil,
        isEnabled: Bool,
        delaySeconds: Int,
        desiredStates: [String: JSONValue],
        additionalFields: [String: JSONValue] = [:]
    ) -> JSONValue {
        var object = additionalFields
        for key in knownCountdownKeys {
            object.removeValue(forKey: key)
        }
        if let id {
            object["id"] = .string(id)
        }
        object["enable"] = .bool(isEnabled)
        object["delay"] = .number(Double(delaySeconds))
        object["desired_states"] = .object(desiredStates)
        return .object(object)
    }

    static func removeCountdownRulesParameters(ids: [String]?) -> JSONValue {
        guard let ids, !ids.isEmpty else {
            return .object(["remove_all": .bool(true)])
        }
        return .object([
            "remove_all": .bool(false),
            "rule_list": .array(ids.map { .object(["id": .string($0)]) })
        ])
    }

    // MARK: - Away mode / antitheft

    private static let knownAwayModeKeys: Set<String> = [
        "id", "enable", "year", "month", "day", "week_day", "mode", "frequency",
        "start_min", "start_time_offset", "start_time_type",
        "end_min", "end_time_offset", "end_time_type"
    ]

    static func awayModeList(from response: JSONValue?) -> DeviceAwayModeRuleList? {
        guard let response else { return nil }
        let rules = response["rule_list"]?.arrayValue?.compactMap(awayModeRule(from:)) ?? []
        return DeviceAwayModeRuleList(
            isEnabled: bool(response["enable"]),
            maximumRules: response["antitheft_rule_max_count"]?.intValue,
            rules: rules
        )
    }

    static func awayModeRule(from value: JSONValue) -> DeviceAwayModeRule? {
        guard let object = value.objectValue else { return nil }
        let start = automationTime(
            kind: string(object["start_time_type"]) ?? "normal",
            minuteOfDay: object["start_min"]?.intValue,
            offsetMinutes: object["start_time_offset"]?.intValue
        )
        let end = automationTime(
            kind: string(object["end_time_type"]) ?? "normal",
            minuteOfDay: object["end_min"]?.intValue,
            offsetMinutes: object["end_time_offset"]?.intValue
        )
        let repeatDays: WeekdaySet? = string(object["mode"]) == "repeat"
            ? WeekdaySet(bits: object["week_day"]?.intValue ?? 0)
            : nil
        return DeviceAwayModeRule(
            id: string(object["id"]),
            isEnabled: bool(object["enable"]) ?? false,
            startTime: start,
            endTime: end,
            repeatDays: repeatDays,
            frequency: object["frequency"]?.intValue,
            additionalFields: object.filter { !knownAwayModeKeys.contains($0.key) }
        )
    }

    static func wireAwayModeRule(_ rule: DeviceAwayModeRule, includeID: Bool) -> JSONValue {
        var object = rule.additionalFields
        for key in knownAwayModeKeys {
            object.removeValue(forKey: key)
        }
        if includeID, let id = rule.id {
            object["id"] = .string(id)
        }
        object["enable"] = .bool(rule.isEnabled)
        // Repeat rules observed on SMART firmware carry zero date fields. The
        // device evaluates the weekly window rather than these placeholders.
        object["year"] = .number(0)
        object["month"] = .number(0)
        object["day"] = .number(0)
        object.merge(timeFields(rule.startTime, minuteKey: "start_min", offsetKey: "start_time_offset", typeKey: "start_time_type")) { _, new in new }
        object.merge(timeFields(rule.endTime, minuteKey: "end_min", offsetKey: "end_time_offset", typeKey: "end_time_type")) { _, new in new }
        if let repeatDays = rule.repeatDays {
            object["mode"] = .string("repeat")
            object["week_day"] = .number(Double(repeatDays.bits))
        } else {
            object["mode"] = .string("once")
            object["week_day"] = .number(0)
        }
        object["frequency"] = .number(Double(rule.frequency ?? 5))
        return .object(object)
    }

    static func removeAwayModeRulesParameters(ids: [String]?) -> JSONValue {
        guard let ids, !ids.isEmpty else {
            return .object(["remove_all": .bool(true)])
        }
        return .object([
            "remove_all": .bool(false),
            "rule_list": .array(ids.map { .object(["id": .string($0)]) })
        ])
    }

    static func setAwayModeEnabledParameters(_ enabled: Bool) -> JSONValue {
        .object(["enable": .bool(enabled)])
    }

    // MARK: - Shared scalar/time conversion

    private static func automationTime(kind: String, minuteOfDay: Int?, offsetMinutes: Int?) -> DeviceAutomationTime {
        switch kind {
        case "", "normal":
            guard let minuteOfDay, minuteOfDay >= 0, minuteOfDay < 24 * 60 else {
                return .unsupported(kind: kind.isEmpty ? "normal" : kind, minuteOfDay: minuteOfDay, offsetMinutes: offsetMinutes)
            }
            return .clock(hour: minuteOfDay / 60, minute: minuteOfDay % 60)
        case "sunrise":
            guard let offsetMinutes else {
                return .unsupported(kind: kind, minuteOfDay: minuteOfDay, offsetMinutes: nil)
            }
            return .sunrise(offsetMinutes: offsetMinutes)
        case "sunset":
            guard let offsetMinutes else {
                return .unsupported(kind: kind, minuteOfDay: minuteOfDay, offsetMinutes: nil)
            }
            return .sunset(offsetMinutes: offsetMinutes)
        default:
            return .unsupported(kind: kind, minuteOfDay: minuteOfDay, offsetMinutes: offsetMinutes)
        }
    }

    private static func timeFields(_ time: DeviceAutomationTime, minuteKey: String, offsetKey: String, typeKey: String) -> [String: JSONValue] {
        switch time {
        case .clock(let hour, let minute):
            return [
                typeKey: .string("normal"),
                minuteKey: .number(Double(hour * 60 + minute)),
                offsetKey: .number(0)
            ]
        case .sunrise(let offset):
            return [
                typeKey: .string("sunrise"),
                minuteKey: .number(0),
                offsetKey: .number(Double(offset))
            ]
        case .sunset(let offset):
            return [
                typeKey: .string("sunset"),
                minuteKey: .number(0),
                offsetKey: .number(Double(offset))
            ]
        case .unsupported(let kind, let minuteOfDay, let offsetMinutes):
            var fields: [String: JSONValue] = [typeKey: .string(kind)]
            if let minuteOfDay {
                fields[minuteKey] = .number(Double(minuteOfDay))
            }
            if let offsetMinutes {
                fields[offsetKey] = .number(Double(offsetMinutes))
            }
            return fields
        }
    }

    private static func bool(_ value: JSONValue?) -> Bool? {
        if let bool = value?.boolValue { return bool }
        if let int = value?.intValue { return int != 0 }
        if let string = value?.stringValue {
            switch string.lowercased() {
            case "true", "on", "1": return true
            case "false", "off", "0": return false
            default: break
            }
        }
        return nil
    }

    private static func string(_ value: JSONValue?) -> String? {
        value?.stringValue
    }
}
