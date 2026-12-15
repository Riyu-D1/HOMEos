import Foundation
import HomeCore

// MARK: - View state

/// Value input for the device-local automation sections. The shell-owned
/// model publishes a new value after every load/operation; views render it
/// without adapters, formatters-in-body or backend access.
public enum DeviceAutomationLoadState: Equatable, Sendable {
    case loading
    /// `at` is when the snapshot was read from the device. Countdown
    /// remaining time is honestly derived from that instant rather than
    /// pretending to be live device state.
    case loaded(DeviceAutomationSnapshot, at: Date)
    /// Concise user-facing copy. Underlying error text is diagnostic data and
    /// is never interpolated into this copy.
    case failed(String)
}

public struct DeviceAutomationViewState: Equatable, Sendable {
    public var loadState: DeviceAutomationLoadState
    /// True while a write operation is in flight. Controls disable themselves
    /// rather than allowing overlapping writes whose order the device does not
    /// guarantee.
    public var isPerformingOperation: Bool
    /// Concise copy for a failed write. Success is never asserted here: the
    /// reloaded snapshot is the confirmation.
    public var operationErrorCopy: String?

    public init(
        loadState: DeviceAutomationLoadState = .loading,
        isPerformingOperation: Bool = false,
        operationErrorCopy: String? = nil
    ) {
        self.loadState = loadState
        self.isPerformingOperation = isPerformingOperation
        self.operationErrorCopy = operationErrorCopy
    }

    public var snapshot: DeviceAutomationSnapshot? {
        guard case .loaded(let snapshot, _) = loadState else { return nil }
        return snapshot
    }
}

/// Committed user edits flowing out of the automation sections. Like
/// `DeviceCommandProposal`, these are deliberate outputs: editors collect
/// draft state locally and only emit one of these on an explicit commit.
public enum DeviceAutomationIntent: Equatable, Sendable {
    case refresh
    /// Add when the rule has no id, edit when it does.
    case saveScheduleRule(DeviceScheduleRule)
    case setScheduleRuleEnabled(id: String, isEnabled: Bool)
    case removeScheduleRule(id: String)
    /// Device-level master switch for the whole schedule list. Rarely needed,
    /// but without it a master-disabled device would be a dead end.
    case setScheduleMasterEnabled(Bool)
    /// Devices allow at most one armed countdown; replacing is explicit.
    case replaceCountdownTimer(delaySeconds: Int, turnOn: Bool)
    case cancelCountdownTimer(id: String)
    case saveAwayModeRule(DeviceAwayModeRule)
    case setAwayModeRuleEnabled(id: String, isEnabled: Bool)
    case removeAwayModeRule(id: String)
    case setAwayModeMasterEnabled(Bool)
}

// MARK: - Row presentation

/// Precomputed row values for the schedule section. `rule` is the source of
/// truth for edits; the text fields exist so views never build formatters or
/// derive copy while rendering.
public struct AutomationScheduleRowPresentation: Identifiable, Equatable, Sendable {
    public var id: String
    public var rule: DeviceScheduleRule
    public var timeText: String
    public var repeatText: String
    public var actionText: String
    public var isEnabled: Bool
    /// Unsupported time types can be displayed honestly but not edited as if
    /// they were understood.
    public var canEdit: Bool
}

public struct AutomationCountdownRowPresentation: Identifiable, Equatable, Sendable {
    public var id: String
    public var rule: DeviceCountdownRule
    public var actionText: String
    /// Remaining seconds at the moment the snapshot was read. Views subtract
    /// elapsed time for display and never treat it as freshly polled truth.
    public var remainingSecondsAtLoad: Int
    public var delayText: String
}

public struct AutomationAwayModeRowPresentation: Identifiable, Equatable, Sendable {
    public var id: String
    public var rule: DeviceAwayModeRule
    public var windowText: String
    public var repeatText: String
    public var isEnabled: Bool
    public var canEdit: Bool
}

public enum DeviceAutomationPresentationFactory {

    public static func scheduleRows(
        _ list: DeviceScheduleRuleList,
        locale: Locale = .current
    ) -> [AutomationScheduleRowPresentation] {
        list.rules.enumerated().map { index, rule in
            AutomationScheduleRowPresentation(
                id: rule.id ?? "schedule-\(index)",
                rule: rule,
                timeText: DeviceAutomationFormatting.timeText(rule.time, locale: locale),
                repeatText: DeviceAutomationFormatting.repeatText(rule.repeatDays),
                actionText: DeviceAutomationFormatting.actionText(rule.desiredStates),
                isEnabled: rule.isEnabled,
                canEdit: ScheduleRuleDraft(rule: rule) != nil
            )
        }
    }

    public static func countdownRows(
        _ list: DeviceCountdownRuleList
    ) -> [AutomationCountdownRowPresentation] {
        list.rules.enumerated().map { index, rule in
            AutomationCountdownRowPresentation(
                id: rule.id ?? "timer-\(index)",
                rule: rule,
                actionText: DeviceAutomationFormatting.actionText(rule.desiredStates),
                remainingSecondsAtLoad: rule.remainingSeconds,
                delayText: DeviceAutomationFormatting.durationText(seconds: rule.delaySeconds)
            )
        }
    }

    public static func awayModeRows(
        _ list: DeviceAwayModeRuleList,
        locale: Locale = .current
    ) -> [AutomationAwayModeRowPresentation] {
        list.rules.enumerated().map { index, rule in
            AutomationAwayModeRowPresentation(
                id: rule.id ?? "away-\(index)",
                rule: rule,
                windowText: "\(DeviceAutomationFormatting.timeText(rule.startTime, locale: locale)) – \(DeviceAutomationFormatting.timeText(rule.endTime, locale: locale))",
                repeatText: DeviceAutomationFormatting.repeatText(rule.repeatDays),
                isEnabled: rule.isEnabled,
                canEdit: AwayModeRuleDraft(rule: rule) != nil
            )
        }
    }
}

// MARK: - Formatting

/// Pure formatting helpers for device-local automation values. Wall-clock
/// times are device-local times: the device evaluates rules in its own
/// configured timezone, so no timezone conversion is applied or implied.
public enum DeviceAutomationFormatting {

    public static func timeText(_ time: DeviceAutomationTime, locale: Locale = .current) -> String {
        switch time {
        case .clock(let hour, let minute):
            return clockText(hour: hour, minute: minute, locale: locale)
        case .sunrise(let offset):
            return solarText(event: "sunrise", offsetMinutes: offset)
        case .sunset(let offset):
            return solarText(event: "sunset", offsetMinutes: offset)
        case .unsupported(let kind, let minuteOfDay, _):
            if let minuteOfDay, minuteOfDay >= 0, minuteOfDay < 24 * 60 {
                return "\(clockText(hour: minuteOfDay / 60, minute: minuteOfDay % 60, locale: locale)) (\(kind))"
            }
            return "Unsupported time (\(kind))"
        }
    }

    public static func solarText(event: String, offsetMinutes: Int) -> String {
        let capitalizedEvent = event.prefix(1).uppercased() + event.dropFirst()
        if offsetMinutes == 0 {
            return capitalizedEvent
        }
        let magnitude = durationText(seconds: abs(offsetMinutes) * 60)
        return offsetMinutes < 0
            ? "\(magnitude) before \(event)"
            : "\(magnitude) after \(event)"
    }

    public static func clockText(hour: Int, minute: Int, locale: Locale = .current) -> String {
        var components = DateComponents()
        components.year = 2000
        components.month = 1
        components.day = 1
        components.hour = hour
        components.minute = minute
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        guard let date = calendar.date(from: components) else {
            return String(format: "%02d:%02d", hour, minute)
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }

    public static func repeatText(_ repeatDays: WeekdaySet?, locale: Locale = .current) -> String {
        guard let repeatDays else { return "Once" }
        if repeatDays == .everyDay { return "Every day" }
        if repeatDays == .weekdays { return "Weekdays" }
        if repeatDays == .weekend { return "Weekends" }
        if repeatDays.isEmpty { return "No days" }
        // Wire order is Sunday-first; locale short symbols are reindexed to
        // match rather than relying on the locale's first-weekday convention.
        let symbols = DeviceAutomationFormatting.shortWeekdaySymbols(locale: locale)
        let ordered: [(WeekdaySet, Int)] = [
            (.sunday, 0), (.monday, 1), (.tuesday, 2), (.wednesday, 3),
            (.thursday, 4), (.friday, 5), (.saturday, 6)
        ]
        return ordered.compactMap { day, index in
            repeatDays.contains(day) ? symbols[index] : nil
        }.joined(separator: ", ")
    }

    /// Action summary for a rule's desired states. The primary on/off meaning
    /// leads; other keys the device or vendor app wrote (brightness, colour)
    /// are acknowledged honestly rather than hidden, because edits preserve
    /// them.
    public static func actionText(_ desiredStates: [String: JSONValue]) -> String {
        let primary: String
        if case .bool(true)? = desiredStates["on"] {
            primary = "Turn on"
        } else if case .bool(false)? = desiredStates["on"] {
            primary = "Turn off"
        } else {
            primary = "Set state"
        }
        let extras = desiredStates.keys
            .filter { $0 != "on" }
            .sorted()
            .map(friendlyStateName(_:))
        guard !extras.isEmpty else { return primary }
        return "\(primary) · also sets \(extras.joined(separator: ", "))"
    }

    public static func friendlyStateName(_ key: String) -> String {
        switch key {
        case "brightness": return "brightness"
        case "color_temp", "color_temperature": return "colour temperature"
        case "hue", "saturation": return "colour"
        case "transition_period": return "transition"
        default: return key.replacingOccurrences(of: "_", with: " ")
        }
    }

    public static func durationText(seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let remainingSeconds = seconds % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours) h") }
        if minutes > 0 { parts.append("\(minutes) min") }
        if parts.isEmpty || (hours == 0 && minutes > 0 && remainingSeconds > 0) {
            if remainingSeconds > 0 { parts.append("\(remainingSeconds) s") }
        }
        return parts.isEmpty ? "0 s" : parts.joined(separator: " ")
    }

    /// Sunday-first short weekday symbols matching the wire bit order.
    /// Foundation's calendar symbols are Sunday-first regardless of the
    /// locale's first-weekday convention.
    public static func shortWeekdaySymbols(locale: Locale = .current) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return calendar.shortWeekdaySymbols
    }

    /// Remaining time display for an armed countdown, derived from the
    /// snapshot read instant. Negative elapsed clamping is deliberate: a
    /// sheet staying open past zero means the timer has very likely fired,
    /// which is honest "finishing" copy rather than a fake zero freeze.
    public static func countdownRemainingSeconds(
        remainingSecondsAtLoad: Int,
        loadedAt: Date,
        now: Date
    ) -> Int {
        max(0, remainingSecondsAtLoad - Int(now.timeIntervalSince(loadedAt)))
    }
}



// MARK: - Schedule rule draft

/// Editor draft for one schedule rule. Local draft state is edited freely;
/// `makeRule()` produces the validated value only on an explicit save.
/// Desired-state keys other than `on` (written by the vendor app or newer
/// firmware) are preserved untouched through an edit.
public struct ScheduleRuleDraft: Equatable, Sendable {
    public enum TimeKind: String, Equatable, Sendable, CaseIterable {
        case clock
        case sunrise
        case sunset
    }

    public var actionOn: Bool
    public var timeKind: TimeKind
    public var hour: Int
    public var minute: Int
    /// Signed minutes relative to the solar event; negative is before.
    public var solarOffsetMinutes: Int
    /// Empty means a one-shot rule.
    public var repeatDays: WeekdaySet
    /// Desired-state keys other than `on`, preserved verbatim on save.
    public var extraDesiredStates: [String: JSONValue]

    public var ruleID: String?
    public var isEnabled: Bool
    public var additionalFields: [String: JSONValue]

    /// New-rule default: turns the device on at 19:00 every day.
    public init() {
        self.actionOn = true
        self.timeKind = .clock
        self.hour = 19
        self.minute = 0
        self.solarOffsetMinutes = 0
        self.repeatDays = .everyDay
        self.extraDesiredStates = [:]
        self.ruleID = nil
        self.isEnabled = true
        self.additionalFields = [:]
    }

    /// Returns nil for rules whose time type is outside the editable model;
    /// the section displays such rules honestly without offering an edit that
    /// would silently rewrite them.
    public init?(rule: DeviceScheduleRule) {
        switch rule.time {
        case .clock(let hour, let minute):
            self.timeKind = .clock
            self.hour = hour
            self.minute = minute
            self.solarOffsetMinutes = 0
        case .sunrise(let offset):
            self.timeKind = .sunrise
            self.hour = 19
            self.minute = 0
            self.solarOffsetMinutes = offset
        case .sunset(let offset):
            self.timeKind = .sunset
            self.hour = 19
            self.minute = 0
            self.solarOffsetMinutes = offset
        case .unsupported:
            return nil
        }
        if case .bool(let on)? = rule.desiredStates["on"] {
            self.actionOn = on
        } else {
            self.actionOn = true
        }
        self.repeatDays = rule.repeatDays ?? .none
        self.extraDesiredStates = rule.desiredStates.filter { $0.key != "on" }
        self.ruleID = rule.id
        self.isEnabled = rule.isEnabled
        self.additionalFields = rule.additionalFields
    }

    public func makeRule() throws -> DeviceScheduleRule {
        let time: DeviceAutomationTime
        switch timeKind {
        case .clock:
            time = .clock(hour: hour, minute: minute)
        case .sunrise:
            time = .sunrise(offsetMinutes: solarOffsetMinutes)
        case .sunset:
            time = .sunset(offsetMinutes: solarOffsetMinutes)
        }
        var desiredStates = extraDesiredStates
        desiredStates["on"] = .bool(actionOn)
        let rule = DeviceScheduleRule(
            id: ruleID,
            isEnabled: isEnabled,
            time: time,
            repeatDays: repeatDays.isEmpty ? nil : repeatDays,
            desiredStates: desiredStates,
            additionalFields: additionalFields
        )
        try rule.validate()
        return rule
    }

    public static func isEditable(time: DeviceAutomationTime) -> Bool {
        if case .unsupported = time { return false }
        return true
    }
}

// MARK: - Away-mode rule draft

public struct AwayModeRuleDraft: Equatable, Sendable {
    public var startTimeKind: ScheduleRuleDraft.TimeKind
    public var startHour: Int
    public var startMinute: Int
    public var startSolarOffsetMinutes: Int
    public var endTimeKind: ScheduleRuleDraft.TimeKind
    public var endHour: Int
    public var endMinute: Int
    public var endSolarOffsetMinutes: Int
    public var repeatDays: WeekdaySet

    public var ruleID: String?
    public var isEnabled: Bool
    public var frequency: Int?
    public var additionalFields: [String: JSONValue]

    /// New-window default: sunset to 23:30 every day.
    public init() {
        self.startTimeKind = .sunset
        self.startHour = 18
        self.startMinute = 0
        self.startSolarOffsetMinutes = 0
        self.endTimeKind = .clock
        self.endHour = 23
        self.endMinute = 30
        self.endSolarOffsetMinutes = 0
        self.repeatDays = .everyDay
        self.ruleID = nil
        self.isEnabled = true
        self.frequency = nil
        self.additionalFields = [:]
    }

    public init?(rule: DeviceAwayModeRule) {
        guard let start = Self.decompose(rule.startTime),
              let end = Self.decompose(rule.endTime) else {
            return nil
        }
        (self.startTimeKind, self.startHour, self.startMinute, self.startSolarOffsetMinutes) = start
        (self.endTimeKind, self.endHour, self.endMinute, self.endSolarOffsetMinutes) = end
        self.repeatDays = rule.repeatDays ?? .none
        self.ruleID = rule.id
        self.isEnabled = rule.isEnabled
        self.frequency = rule.frequency
        self.additionalFields = rule.additionalFields
    }

    private static func decompose(
        _ time: DeviceAutomationTime
    ) -> (ScheduleRuleDraft.TimeKind, Int, Int, Int)? {
        switch time {
        case .clock(let hour, let minute):
            return (.clock, hour, minute, 0)
        case .sunrise(let offset):
            return (.sunrise, 6, 0, offset)
        case .sunset(let offset):
            return (.sunset, 18, 0, offset)
        case .unsupported:
            return nil
        }
    }

    public func makeRule() throws -> DeviceAwayModeRule {
        let rule = DeviceAwayModeRule(
            id: ruleID,
            isEnabled: isEnabled,
            startTime: makeTime(kind: startTimeKind, hour: startHour, minute: startMinute, solarOffset: startSolarOffsetMinutes),
            endTime: makeTime(kind: endTimeKind, hour: endHour, minute: endMinute, solarOffset: endSolarOffsetMinutes),
            repeatDays: repeatDays.isEmpty ? nil : repeatDays,
            frequency: frequency,
            additionalFields: additionalFields
        )
        try rule.validate()
        return rule
    }

    private func makeTime(
        kind: ScheduleRuleDraft.TimeKind,
        hour: Int,
        minute: Int,
        solarOffset: Int
    ) -> DeviceAutomationTime {
        switch kind {
        case .clock: return .clock(hour: hour, minute: minute)
        case .sunrise: return .sunrise(offsetMinutes: solarOffset)
        case .sunset: return .sunset(offsetMinutes: solarOffset)
        }
    }
}

// MARK: - Countdown timer draft

public struct CountdownTimerDraft: Equatable, Sendable {
    public static let maximumDelaySeconds = 24 * 60 * 60

    public var hours: Int
    public var minutes: Int
    public var turnOn: Bool

    public init(hours: Int = 0, minutes: Int = 30, turnOn: Bool = false) {
        self.hours = hours
        self.minutes = minutes
        self.turnOn = turnOn
    }

    public var delaySeconds: Int {
        hours * 3600 + minutes * 60
    }

    public var isValid: Bool {
        delaySeconds > 0 && delaySeconds <= Self.maximumDelaySeconds
    }
}
