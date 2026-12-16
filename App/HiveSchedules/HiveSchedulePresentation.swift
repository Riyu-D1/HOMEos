import Foundation
import HomeCore

struct HiveScheduleSlotPresentation: Identifiable, Equatable, Sendable {
    var id: String
    var minute: Int
    var timeText: String
    var valueText: String
    var accessibilityText: String
}

struct HiveScheduleDayPresentation: Identifiable, Equatable, Sendable {
    var day: HiveScheduleDay
    var title: String
    var shortTitle: String
    var slots: [HiveScheduleSlotPresentation]

    var id: String { day.rawValue }

    var slotCountText: String {
        slots.count == 1 ? "1 slot" : "\(slots.count) slots"
    }
}

struct HiveScheduleProgressionRowPresentation: Identifiable, Equatable, Sendable {
    enum Relationship: String, Equatable, Sendable {
        case now
        case next
        case later
    }

    var relationship: Relationship
    var title: String
    var dayTitle: String
    var timeText: String
    var valueText: String
    var detailText: String

    var id: String { relationship.rawValue }

    var accessibilityText: String {
        "\(title): \(dayTitle) at \(timeText), \(valueText). \(detailText)"
    }
}

struct HiveScheduleProgressionPresentation: Equatable, Sendable {
    var rows: [HiveScheduleProgressionRowPresentation]
    var modeExplanation: String
    var generatedAtText: String
}

struct HiveSchedulePresentation: Equatable, Sendable {
    var kind: HiveScheduleKind
    var timeZoneIdentifier: String
    var timeZoneCopy: String
    var slotCount: Int
    var slotCountText: String
    var days: [HiveScheduleDayPresentation]
    var progression: HiveScheduleProgressionPresentation?
}

struct HiveScheduleEditableSlotPresentation: Identifiable, Equatable, Sendable {
    var slotID: UUID
    var startMinute: Int
    var timeText: String
    var timeEditDate: Date
    var valueText: String
    var heatingTargetCelsius: Double?
    var hotWaterIsOn: Bool?

    var id: UUID { slotID }
}

struct HiveScheduleEditableDayPresentation: Identifiable, Equatable, Sendable {
    var day: HiveScheduleDay
    var title: String
    var shortTitle: String
    var slots: [HiveScheduleEditableSlotPresentation]

    var id: String { day.rawValue }

    var slotCountText: String {
        slots.count == 1 ? "1 slot" : "\(slots.count) slots"
    }
}

struct HiveScheduleDraftPresentation: Equatable, Sendable {
    var days: [HiveScheduleEditableDayPresentation]
    var slotCount: Int
    var timeZone: TimeZone

    func day(_ day: HiveScheduleDay) -> HiveScheduleEditableDayPresentation? {
        days.first { $0.day == day }
    }
}

struct HiveScheduleValidationIssuePresentation: Identifiable, Equatable, Sendable {
    var id: String
    var message: String
}

enum HiveScheduleReviewChangeKind: String, Equatable, Sendable {
    case unchanged
    case valueChanged
    case added
    case removed

    var title: String {
        switch self {
        case .unchanged: return "Unchanged"
        case .valueChanged: return "Changed"
        case .added: return "Added"
        case .removed: return "Removed"
        }
    }
}

struct HiveScheduleReviewSlotRow: Identifiable, Equatable, Sendable {
    var minute: Int
    var timeText: String
    var originalValueText: String?
    var replacementValueText: String?
    var changeKind: HiveScheduleReviewChangeKind

    var id: String { "\(minute)-\(changeKind.rawValue)" }

    var accessibilityText: String {
        switch changeKind {
        case .unchanged:
            return "\(timeText), unchanged at \(replacementValueText ?? "the same value")"
        case .valueChanged:
            return "\(timeText), changing from \(originalValueText ?? "no confirmed value") to \(replacementValueText ?? "no replacement value")"
        case .added:
            return "\(timeText), added at \(replacementValueText ?? "the replacement value")"
        case .removed:
            return "\(timeText), confirmed \(originalValueText ?? "value") removed"
        }
    }
}

struct HiveScheduleReviewDayPresentation: Identifiable, Equatable, Sendable {
    var day: HiveScheduleDay
    var title: String
    var rows: [HiveScheduleReviewSlotRow]

    var id: String { day.rawValue }
}

struct HiveScheduleReplacementChangeSummary: Equatable, Sendable {
    var originalSlotCount: Int
    var replacementSlotCount: Int
    var addedCount: Int
    var removedCount: Int
    var valueChangedCount: Int
    var changedDays: [HiveScheduleDay]

    var changeCountText: String {
        var parts: [String] = []
        if addedCount > 0 { parts.append(addedCount == 1 ? "1 slot added" : "\(addedCount) slots added") }
        if removedCount > 0 { parts.append(removedCount == 1 ? "1 slot removed" : "\(removedCount) slots removed") }
        if valueChangedCount > 0 { parts.append(valueChangedCount == 1 ? "1 value changed" : "\(valueChangedCount) values changed") }
        return parts.isEmpty ? "no slot differences" : parts.joined(separator: ", ")
    }

    var changeCountSentenceText: String {
        let text = changeCountText
        guard let first = text.first else { return text }
        return first.uppercased() + String(text.dropFirst())
    }
}

struct HiveScheduleReviewPresentation: Equatable, Sendable {
    var summary: HiveScheduleReplacementChangeSummary
    var timeZoneCopy: String
    var days: [HiveScheduleReviewDayPresentation]
}

struct HiveScheduleReplacementConfirmation: Identifiable, Equatable, Sendable {
    var id: UUID
    var title: String
    var message: String
    var actionTitle: String

    init(id: UUID = UUID(), title: String, message: String, actionTitle: String) {
        self.id = id
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
    }
}

/// Formatter construction is scoped to one presentation-mapping pass. Views
/// receive only strings/rows below; they neither construct formatters nor sort
/// schedule data in `body`.
private struct HiveScheduleFormattingContext {
    let minuteFormatter: DateFormatter
    let occurrenceFormatter: DateFormatter
    let loadTimeFormatter: DateFormatter
    let numberFormatter: NumberFormatter
    let weekdaySymbols: [String]
    let shortWeekdaySymbols: [String]
    let resolvedTimeZone: TimeZone

    init(locale: Locale, timeZoneIdentifier: String) {
        resolvedTimeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current

        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        utcCalendar.locale = locale

        minuteFormatter = DateFormatter()
        minuteFormatter.locale = locale
        minuteFormatter.calendar = utcCalendar
        minuteFormatter.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        minuteFormatter.dateStyle = .none
        minuteFormatter.timeStyle = .short

        occurrenceFormatter = DateFormatter()
        occurrenceFormatter.locale = locale
        occurrenceFormatter.calendar = Calendar(identifier: .gregorian)
        occurrenceFormatter.timeZone = resolvedTimeZone
        occurrenceFormatter.dateStyle = .none
        occurrenceFormatter.timeStyle = .short

        loadTimeFormatter = DateFormatter()
        loadTimeFormatter.locale = locale
        loadTimeFormatter.calendar = .current
        loadTimeFormatter.timeZone = .current
        loadTimeFormatter.dateStyle = .none
        loadTimeFormatter.timeStyle = .short

        numberFormatter = NumberFormatter()
        numberFormatter.locale = locale
        numberFormatter.numberStyle = .decimal
        numberFormatter.minimumFractionDigits = 1
        numberFormatter.maximumFractionDigits = 1

        let weekdayFormatter = DateFormatter()
        weekdayFormatter.locale = locale
        weekdaySymbols = weekdayFormatter.weekdaySymbols
        shortWeekdaySymbols = weekdayFormatter.shortWeekdaySymbols
    }

    func minuteText(_ minute: Int) -> String {
        let date = HiveScheduleEditingReducer.defaultDate(forMinute: minute)
        return minuteFormatter.string(from: date)
    }

    func occurrenceText(_ date: Date) -> String {
        occurrenceFormatter.string(from: date)
    }

    func loadTimeText(_ date: Date) -> String {
        loadTimeFormatter.string(from: date)
    }

    func celsius(_ value: Double) -> String {
        let number = numberFormatter.string(from: NSNumber(value: value)) ?? String(format: "%.1f", value)
        return "\(number)°C"
    }

    func dayTitle(_ day: HiveScheduleDay) -> String {
        weekdaySymbol(day, symbols: weekdaySymbols, fallback: day.rawValue.capitalized)
    }

    func shortDayTitle(_ day: HiveScheduleDay) -> String {
        weekdaySymbol(day, symbols: shortWeekdaySymbols, fallback: String(day.rawValue.prefix(3)).capitalized)
    }

    private func weekdaySymbol(_ day: HiveScheduleDay, symbols: [String], fallback: String) -> String {
        // DateFormatter weekday symbols are Sunday-first; Hive days are Monday-first.
        let hiveIndex = HiveScheduleDay.allCases.firstIndex(of: day) ?? 0
        let formatterIndex = (hiveIndex + 1) % 7
        guard symbols.indices.contains(formatterIndex), !symbols[formatterIndex].isEmpty else {
            return fallback
        }
        return symbols[formatterIndex]
    }
}

enum HiveSchedulePresentationFactory {
    static func makePresentation(
        schedule: HiveWeeklySchedule,
        modeContext: HiveScheduleModeContext,
        now: Date,
        loadedAt: Date,
        locale: Locale = .current,
        stateProvenanceCopy: String = "Hive cloud state is poll-derived, not realtime."
    ) -> HiveSchedulePresentation {
        let formatting = HiveScheduleFormattingContext(locale: locale, timeZoneIdentifier: schedule.timeZoneIdentifier)
        let days = HiveScheduleDay.allCases.map { day in
            makeDay(day: day, slots: schedule.days[day] ?? [], formatting: formatting)
        }
        let slotCount = days.reduce(0) { $0 + $1.slots.count }
        return HiveSchedulePresentation(
            kind: schedule.kind,
            timeZoneIdentifier: schedule.timeZoneIdentifier,
            timeZoneCopy: timeZoneCopy(identifier: schedule.timeZoneIdentifier),
            slotCount: slotCount,
            slotCountText: slotCount == 1 ? "1 slot" : "\(slotCount) slots",
            days: days,
            progression: makeProgression(
                schedule: schedule,
                modeContext: modeContext,
                now: now,
                loadedAt: loadedAt,
                formatting: formatting,
                stateProvenanceCopy: stateProvenanceCopy
            )
        )
    }

    static func makeDraftPresentation(
        draft: HiveScheduleEditorDraft,
        locale: Locale = .current
    ) -> HiveScheduleDraftPresentation {
        let formatting = HiveScheduleFormattingContext(locale: locale, timeZoneIdentifier: draft.timeZoneIdentifier)
        let days = HiveScheduleDay.allCases.map { day in
            let slots = (draft.days[day] ?? []).map { slot -> HiveScheduleEditableSlotPresentation in
                let valueText: String
                let heatingTarget: Double?
                let hotWaterIsOn: Bool?
                switch slot.value {
                case .heating(let target):
                    valueText = formatting.celsius(target)
                    heatingTarget = target
                    hotWaterIsOn = nil
                case .hotWater(let isOn):
                    valueText = isOn ? "On" : "Off"
                    heatingTarget = nil
                    hotWaterIsOn = isOn
                }
                return HiveScheduleEditableSlotPresentation(
                    slotID: slot.id,
                    startMinute: slot.startMinute,
                    timeText: formatting.minuteText(slot.startMinute),
                    timeEditDate: HiveScheduleEditingReducer.defaultDate(
                        forMinute: slot.startMinute,
                        timeZoneIdentifier: draft.timeZoneIdentifier
                    ),
                    valueText: valueText,
                    heatingTargetCelsius: heatingTarget,
                    hotWaterIsOn: hotWaterIsOn
                )
            }
            return HiveScheduleEditableDayPresentation(
                day: day,
                title: formatting.dayTitle(day),
                shortTitle: formatting.shortDayTitle(day),
                slots: slots
            )
        }
        return HiveScheduleDraftPresentation(
            days: days,
            slotCount: days.reduce(0) { $0 + $1.slots.count },
            timeZone: formatting.resolvedTimeZone
        )
    }

    static func makeReviewPresentation(
        original: HiveWeeklySchedule,
        replacement: HiveWeeklySchedule,
        locale: Locale = .current
    ) -> HiveScheduleReviewPresentation {
        let formatting = HiveScheduleFormattingContext(locale: locale, timeZoneIdentifier: replacement.timeZoneIdentifier)
        var added = 0
        var removed = 0
        var changed = 0
        var changedDays: [HiveScheduleDay] = []
        var dayPresentations: [HiveScheduleReviewDayPresentation] = []

        for day in HiveScheduleDay.allCases {
            let originalSlots = original.days[day] ?? []
            let replacementSlots = replacement.days[day] ?? []
            let originalByMinute = Dictionary(uniqueKeysWithValues: originalSlots.map { ($0.startMinute, $0) })
            let replacementByMinute = Dictionary(uniqueKeysWithValues: replacementSlots.map { ($0.startMinute, $0) })
            let minutes = Array(Set(originalByMinute.keys).union(replacementByMinute.keys)).sorted()
            var dayChanged = false
            let rows = minutes.map { minute -> HiveScheduleReviewSlotRow in
                let current = originalByMinute[minute]
                let replacement = replacementByMinute[minute]
                let kind: HiveScheduleReviewChangeKind
                if let current, let replacement {
                    kind = current.value == replacement.value ? .unchanged : .valueChanged
                } else if replacement != nil {
                    kind = .added
                } else {
                    kind = .removed
                }
                switch kind {
                case .unchanged:
                    break
                case .valueChanged:
                    changed += 1
                    dayChanged = true
                case .added:
                    added += 1
                    dayChanged = true
                case .removed:
                    removed += 1
                    dayChanged = true
                }
                return HiveScheduleReviewSlotRow(
                    minute: minute,
                    timeText: formatting.minuteText(minute),
                    originalValueText: current.map { valueText($0.value, formatting: formatting) },
                    replacementValueText: replacement.map { valueText($0.value, formatting: formatting) },
                    changeKind: kind
                )
            }
            if dayChanged { changedDays.append(day) }
            dayPresentations.append(HiveScheduleReviewDayPresentation(
                day: day,
                title: formatting.dayTitle(day),
                rows: rows
            ))
        }

        return HiveScheduleReviewPresentation(
            summary: HiveScheduleReplacementChangeSummary(
                originalSlotCount: original.days.values.reduce(0) { $0 + $1.count },
                replacementSlotCount: replacement.days.values.reduce(0) { $0 + $1.count },
                addedCount: added,
                removedCount: removed,
                valueChangedCount: changed,
                changedDays: changedDays
            ),
            timeZoneCopy: timeZoneCopy(identifier: replacement.timeZoneIdentifier),
            days: dayPresentations
        )
    }

    static func makeConfirmation(
        deviceName: String,
        original: HiveWeeklySchedule,
        replacement: HiveWeeklySchedule,
        locale: Locale = .current
    ) -> HiveScheduleReplacementConfirmation {
        let review = makeReviewPresentation(original: original, replacement: replacement, locale: locale)
        let kindTitle = replacement.kind == .heating ? "heating" : "hot-water"
        let changedDayCopy: String
        if review.summary.changedDays.isEmpty {
            changedDayCopy = "No slot differences were detected, but the whole week would still be rewritten."
        } else {
            let formatting = HiveScheduleFormattingContext(locale: locale, timeZoneIdentifier: replacement.timeZoneIdentifier)
            let dayNames = review.summary.changedDays.map { formatting.dayTitle($0) }.joined(separator: ", ")
            changedDayCopy = "Changes affect \(dayNames): \(review.summary.changeCountText)."
        }

        let message = "This replaces the entire seven-day \(kindTitle) schedule for \(deviceName) as one whole week. The replacement contains \(review.summary.replacementSlotCount) slots using times in the \(replacement.timeZoneIdentifier) account time zone. The week most recently confirmed by HOMEos contains \(review.summary.originalSlotCount) slots; unchanged rows are still rewritten because Hive does not patch individual days or slots. The write is not a merge; changes made elsewhere after that confirmed load are overwritten if this replacement succeeds. \(changedDayCopy) After writing, HOMEos re-reads the whole week from Hive and requires an exact match before reporting success."
        return HiveScheduleReplacementConfirmation(
            title: "Replace \(kindTitle) schedule?",
            message: message,
            actionTitle: "Replace schedule"
        )
    }

    static func validationIssuePresentations(
        for issues: [HiveScheduleEditorValidationIssue],
        timeZoneIdentifier: String,
        locale: Locale = .current
    ) -> [HiveScheduleValidationIssuePresentation] {
        let formatting = HiveScheduleFormattingContext(locale: locale, timeZoneIdentifier: timeZoneIdentifier)
        return issues.map { issue in
            let id: String
            let message: String
            switch issue {
            case .missingDay(let day):
                id = "missing.\(day.rawValue)"
                message = "\(formatting.dayTitle(day)) is missing. All seven days must be present before review."
            case .emptyDay(let day):
                id = "empty.\(day.rawValue)"
                message = "\(formatting.dayTitle(day)) has no slots. Add at least one slot before reviewing."
            case .invalidStartMinute(let day, let minute):
                id = "invalid-minute.\(day.rawValue).\(minute)"
                message = "\(formatting.dayTitle(day)) has a start minute outside the 24-hour day: \(minute)."
            case .duplicateStartMinute(let day, let minute):
                id = "duplicate.\(day.rawValue).\(minute)"
                message = "\(formatting.dayTitle(day)) has more than one slot at \(formatting.minuteText(minute)). Change one start time."
            case .mismatchedValueKind(let day, let minute):
                id = "wrong-kind.\(day.rawValue).\(minute)"
                message = "\(formatting.dayTitle(day)) at \(formatting.minuteText(minute)) uses the wrong value type for this schedule."
            case .invalidTargetTemperature(let day, let minute):
                id = "invalid-target.\(day.rawValue).\(minute)"
                message = "\(formatting.dayTitle(day)) at \(formatting.minuteText(minute)) has an invalid heating target."
            case .targetTemperatureOutOfRange(let day, let minute, _, let minimum, let maximum):
                id = "target-range.\(day.rawValue).\(minute)"
                message = "\(formatting.dayTitle(day)) at \(formatting.minuteText(minute)) must be between \(formatting.celsius(minimum)) and \(formatting.celsius(maximum))."
            }
            return HiveScheduleValidationIssuePresentation(id: id, message: message)
        }
    }

    static func timeZoneCopy(identifier: String) -> String {
        if TimeZone(identifier: identifier) != nil {
            return "Slot times use the Hive account time zone \(identifier)."
        }
        return "Hive reported the unrecognised time zone \(identifier). Slot labels remain the reported local times; now/next falls back to this iPad’s time zone."
    }

    private static func makeDay(
        day: HiveScheduleDay,
        slots: [HiveScheduleSlot],
        formatting: HiveScheduleFormattingContext
    ) -> HiveScheduleDayPresentation {
        HiveScheduleDayPresentation(
            day: day,
            title: formatting.dayTitle(day),
            shortTitle: formatting.shortDayTitle(day),
            slots: slots.map { slot in
                let valueText = valueText(slot.value, formatting: formatting)
                let timeText = formatting.minuteText(slot.startMinute)
                return HiveScheduleSlotPresentation(
                    id: "\(day.rawValue).\(slot.startMinute)",
                    minute: slot.startMinute,
                    timeText: timeText,
                    valueText: valueText,
                    accessibilityText: "\(timeText), \(valueText)"
                )
            }
        )
    }

    private static func makeProgression(
        schedule: HiveWeeklySchedule,
        modeContext: HiveScheduleModeContext,
        now: Date,
        loadedAt: Date,
        formatting: HiveScheduleFormattingContext,
        stateProvenanceCopy: String
    ) -> HiveScheduleProgressionPresentation? {
        guard let progression = schedule.nowNextLater(at: now) else { return nil }
        let rows: [HiveScheduleProgressionRowPresentation] = [
            makeProgressionRow(.now, title: "Now", occurrence: progression.now, formatting: formatting),
            makeProgressionRow(.next, title: "Next", occurrence: progression.next, formatting: formatting),
            makeProgressionRow(.later, title: "Later", occurrence: progression.later, formatting: formatting)
        ]
        return HiveScheduleProgressionPresentation(
            rows: rows,
            modeExplanation: modeContext.explanatoryCopy + " Calculated at the shown check time; it does not update continuously.",
            generatedAtText: "Checked at \(formatting.loadTimeText(loadedAt)). \(stateProvenanceCopy)"
        )
    }

    private static func makeProgressionRow(
        _ relationship: HiveScheduleProgressionRowPresentation.Relationship,
        title: String,
        occurrence: HiveScheduleOccurrence,
        formatting: HiveScheduleFormattingContext
    ) -> HiveScheduleProgressionRowPresentation {
        let startDayTitle = formatting.dayTitle(occurrence.day)
        let timeText = formatting.occurrenceText(occurrence.startsAt)
        let endText = formatting.occurrenceText(occurrence.endsAt)
        let endDay = dayTitle(forOccurrenceDate: occurrence.endsAt, fallbackDay: occurrence.day, formatting: formatting)
        // This row is schedule arithmetic even when Schedule mode is active.
        // “Active” or “runs” would falsely imply proof of device behaviour in
        // Manual/Off modes or while the device is unavailable, so the row only
        // states when the slot ends.
        let endDetail = endDay == startDayTitle ? "Ends at \(endText)" : "Ends \(endDay) at \(endText)"
        return HiveScheduleProgressionRowPresentation(
            relationship: relationship,
            title: title,
            dayTitle: startDayTitle,
            timeText: timeText,
            valueText: valueText(occurrence.slot.value, formatting: formatting),
            detailText: endDetail
        )
    }

    private static func dayTitle(
        forOccurrenceDate date: Date,
        fallbackDay: HiveScheduleDay,
        formatting: HiveScheduleFormattingContext
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = formatting.resolvedTimeZone
        let weekday = calendar.component(.weekday, from: date)
        let hiveIndex = (weekday + 5) % 7
        let day = HiveScheduleDay.allCases.indices.contains(hiveIndex) ? HiveScheduleDay.allCases[hiveIndex] : fallbackDay
        return formatting.dayTitle(day)
    }

    private static func valueText(_ value: HiveScheduleValue, formatting: HiveScheduleFormattingContext) -> String {
        switch value {
        case .heating(let target):
            return formatting.celsius(target)
        case .hotWater(let isOn):
            return isOn ? "On" : "Off"
        }
    }
}
