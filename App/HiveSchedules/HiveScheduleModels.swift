import Foundation
import HomeCore

/// Capability-path entry into the adapter-specific Hive schedule feature.
///
/// This is deliberately not a synthetic capability: no schedule entry exists
/// for non-Hive integrations, and Hive devices qualify only through the real
/// thermostat/TRV or hot-water capability they already report. Missing or
/// malformed upstream schedule payloads are handled by the loader rather than
/// being guessed here.
struct HiveScheduleEntry: Equatable, Sendable {
    var kind: HiveScheduleKind
    var minimumHeatingCelsius: Double?
    var maximumHeatingCelsius: Double?

    var title: String {
        switch kind {
        case .heating: return "Weekly heating schedule"
        case .hotWater: return "Weekly hot-water schedule"
        }
    }

    var buttonTitle: String {
        switch kind {
        case .heating: return "View weekly heating schedule"
        case .hotWater: return "View weekly hot-water schedule"
        }
    }

    var explanatoryCopy: String {
        switch kind {
        case .heating:
            return "Inspect or replace all seven heating days. Replacement is whole-week only and needs explicit confirmation."
        case .hotWater:
            return "Inspect or replace all seven hot-water days. Replacement is whole-week only and needs explicit confirmation."
        }
    }
}

enum HiveScheduleEntryPlanner {
    /// Returns every schedule entry supported by the capability path. Heating
    /// products and TRVs share the same `.thermostat` capability path; hot
    /// water uses `.hotWater`. Integration kind remains explicit so a Tapo TRV
    /// never grows a Hive-only adapter feature by accident.
    static func entries(for device: Device, integrationKind explicitKind: IntegrationKind?) -> [HiveScheduleEntry] {
        guard DeviceDetailPresentation.resolvedIntegrationKind(device: device, explicit: explicitKind) == .hive else {
            return []
        }

        var entries: [HiveScheduleEntry] = []
        if case .thermostat(let thermostat)? = device.capability(.thermostat) {
            entries.append(HiveScheduleEntry(
                kind: .heating,
                minimumHeatingCelsius: thermostat.minimumCelsius,
                maximumHeatingCelsius: thermostat.maximumCelsius
            ))
        }
        if device.capability(.hotWater) != nil {
            entries.append(HiveScheduleEntry(
                kind: .hotWater,
                minimumHeatingCelsius: nil,
                maximumHeatingCelsius: nil
            ))
        }
        return entries
    }

    static func entry(
        for device: Device,
        integrationKind explicitKind: IntegrationKind?,
        kind: HiveScheduleKind
    ) -> HiveScheduleEntry? {
        entries(for: device, integrationKind: explicitKind).first { $0.kind == kind }
    }
}

/// Owner-facing context about whether the loaded product is currently in its
/// schedule mode. Schedule arithmetic alone must never be presented as active
/// household behaviour without this distinction.
enum HiveScheduleModeContext: Equatable, Sendable {
    case scheduleModeActive(modeTitle: String)
    case scheduleModeInactive(modeTitle: String)
    case deviceUnavailable(modeTitle: String?)
    case unknown

    static func make(device: Device, kind: HiveScheduleKind) -> HiveScheduleModeContext {
        let modeTitle: String?
        let isScheduleMode: Bool?
        switch kind {
        case .heating:
            if let mode = DeviceStateReader.thermostatMode(device) {
                modeTitle = DeviceCommandProposalFactory.thermostatModeTitle(mode)
                isScheduleMode = mode == .schedule
            } else {
                modeTitle = nil
                isScheduleMode = nil
            }
        case .hotWater:
            if let mode = DeviceStateReader.hotWaterMode(device) {
                modeTitle = DeviceCommandProposalFactory.hotWaterModeTitle(mode)
                isScheduleMode = mode == .schedule
            } else {
                modeTitle = nil
                isScheduleMode = nil
            }
        }

        guard device.connectivity == .online, device.state.isReachable else {
            return .deviceUnavailable(modeTitle: modeTitle)
        }
        guard let modeTitle, let isScheduleMode else { return .unknown }
        return isScheduleMode
            ? .scheduleModeActive(modeTitle: modeTitle)
            : .scheduleModeInactive(modeTitle: modeTitle)
    }

    var explanatoryCopy: String {
        switch self {
        case .scheduleModeActive(let modeTitle):
            return "Current mode is \(modeTitle). “Now” is the scheduled value at the instant this schedule was loaded."
        case .scheduleModeInactive(let modeTitle):
            return "Current mode is \(modeTitle). Hive is not following these slots until Schedule mode is active, so now/next/later is informational."
        case .deviceUnavailable(let modeTitle):
            let availabilityCopy = "Hive does not currently report this device as online and reachable"
            if let modeTitle {
                return "\(availabilityCopy). Its last reported mode is \(modeTitle), so now/next/later is schedule arithmetic, not proof of current behaviour."
            }
            return "\(availabilityCopy), and HOMEos doesn’t know whether Schedule mode is active. Treat now/next/later as schedule arithmetic, not proof of current behaviour."
        case .unknown:
            return "HOMEos doesn’t know whether Schedule mode is active. Treat now/next/later as schedule arithmetic, not proof of current behaviour."
        }
    }
}

/// Stable editable identity is independent of the minute value so duplicates
/// can be shown and corrected instead of collapsing in the UI. Backend-facing
/// validation still rejects duplicate starts before replacement.
struct HiveScheduleEditableSlot: Identifiable, Equatable, Sendable {
    var id: UUID
    var startMinute: Int
    var value: HiveScheduleValue

    init(id: UUID = UUID(), startMinute: Int, value: HiveScheduleValue) {
        self.id = id
        self.startMinute = startMinute
        self.value = value
    }
}

struct HiveScheduleEditorDraft: Equatable, Sendable {
    var kind: HiveScheduleKind
    var timeZoneIdentifier: String
    var minimumHeatingCelsius: Double
    var maximumHeatingCelsius: Double
    var days: [HiveScheduleDay: [HiveScheduleEditableSlot]]

    init(
        schedule: HiveWeeklySchedule,
        minimumHeatingCelsius: Double? = nil,
        maximumHeatingCelsius: Double? = nil
    ) {
        self.kind = schedule.kind
        self.timeZoneIdentifier = schedule.timeZoneIdentifier
        self.minimumHeatingCelsius = minimumHeatingCelsius ?? 5
        self.maximumHeatingCelsius = maximumHeatingCelsius ?? 32
        var editableDays: [HiveScheduleDay: [HiveScheduleEditableSlot]] = [:]
        for day in HiveScheduleDay.allCases {
            editableDays[day] = (schedule.days[day] ?? []).map {
                HiveScheduleEditableSlot(startMinute: $0.startMinute, value: $0.value)
            }
        }
        self.days = editableDays
    }

    func slots(for day: HiveScheduleDay) -> [HiveScheduleEditableSlot] {
        days[day] ?? []
    }

    var slotCount: Int {
        HiveScheduleDay.allCases.reduce(0) { $0 + (days[$1]?.count ?? 0) }
    }
}

enum HiveScheduleEditEvent: Equatable, Sendable {
    case updateStartMinute(day: HiveScheduleDay, slotID: UUID, minute: Int)
    case updateHeatingTarget(day: HiveScheduleDay, slotID: UUID, targetCelsius: Double)
    case updateHotWaterValue(day: HiveScheduleDay, slotID: UUID, isOn: Bool)
    case addSlot(day: HiveScheduleDay)
    case removeSlot(day: HiveScheduleDay, slotID: UUID)
    case copyDay(source: HiveScheduleDay, target: HiveScheduleDay)
}

enum HiveScheduleEditorValidationIssue: Equatable, Sendable {
    case missingDay(HiveScheduleDay)
    case emptyDay(HiveScheduleDay)
    case invalidStartMinute(day: HiveScheduleDay, minute: Int)
    case duplicateStartMinute(day: HiveScheduleDay, minute: Int)
    case mismatchedValueKind(day: HiveScheduleDay, minute: Int)
    case invalidTargetTemperature(day: HiveScheduleDay, minute: Int)
    case targetTemperatureOutOfRange(day: HiveScheduleDay, minute: Int, targetCelsius: Double, minimumCelsius: Double, maximumCelsius: Double)
}

/// Pure draft mutation and backend-rule validation. Views never inspect or
/// mutate adapter payloads; every owner edit passes through these deterministic
/// operations before a whole-week replacement can even be reviewed.
enum HiveScheduleEditingReducer {
    static func reduce(_ draft: HiveScheduleEditorDraft, event: HiveScheduleEditEvent) -> HiveScheduleEditorDraft {
        var next = draft
        switch event {
        case .updateStartMinute(let day, let slotID, let minute):
            updateSlot(in: &next, day: day, slotID: slotID) { slot in
                slot.startMinute = minute
            }
            sortDay(in: &next, day: day)
        case .updateHeatingTarget(let day, let slotID, let targetCelsius):
            guard draft.kind == .heating else { return draft }
            let quantized = quantizeHeatingTarget(targetCelsius, draft: draft)
            updateSlot(in: &next, day: day, slotID: slotID) { slot in
                slot.value = .heating(targetCelsius: quantized)
            }
        case .updateHotWaterValue(let day, let slotID, let isOn):
            guard draft.kind == .hotWater else { return draft }
            updateSlot(in: &next, day: day, slotID: slotID) { slot in
                slot.value = .hotWater(isOn: isOn)
            }
        case .addSlot(let day):
            var slots = next.days[day] ?? []
            guard let minute = nextAvailableStartMinute(usedMinutes: Set(slots.map(\.startMinute)), after: slots.map(\.startMinute).max()) else {
                return draft
            }
            let value = slots.last?.value ?? defaultValue(for: draft)
            slots.append(HiveScheduleEditableSlot(startMinute: minute, value: value))
            next.days[day] = slots.sorted { lhs, rhs in
                if lhs.startMinute != rhs.startMinute { return lhs.startMinute < rhs.startMinute }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        case .removeSlot(let day, let slotID):
            var slots = next.days[day] ?? []
            slots.removeAll { $0.id == slotID }
            next.days[day] = slots
        case .copyDay(let source, let target):
            guard source != target else { return draft }
            next.days[target] = (next.days[source] ?? []).map {
                HiveScheduleEditableSlot(startMinute: $0.startMinute, value: $0.value)
            }
        }
        return next
    }

    static func validationIssues(for draft: HiveScheduleEditorDraft) -> [HiveScheduleEditorValidationIssue] {
        var issues: [HiveScheduleEditorValidationIssue] = []
        for day in HiveScheduleDay.allCases {
            guard let slots = draft.days[day] else {
                issues.append(.missingDay(day))
                continue
            }
            if slots.isEmpty {
                issues.append(.emptyDay(day))
            }
            var minuteCounts: [Int: Int] = [:]
            for slot in slots {
                minuteCounts[slot.startMinute, default: 0] += 1
                if slot.startMinute < 0 || slot.startMinute >= 1_440 {
                    issues.append(.invalidStartMinute(day: day, minute: slot.startMinute))
                }
                switch (draft.kind, slot.value) {
                case (.heating, .heating(let targetCelsius)):
                    if !targetCelsius.isFinite {
                        issues.append(.invalidTargetTemperature(day: day, minute: slot.startMinute))
                    } else if targetCelsius < draft.minimumHeatingCelsius || targetCelsius > draft.maximumHeatingCelsius {
                        issues.append(.targetTemperatureOutOfRange(
                            day: day,
                            minute: slot.startMinute,
                            targetCelsius: targetCelsius,
                            minimumCelsius: draft.minimumHeatingCelsius,
                            maximumCelsius: draft.maximumHeatingCelsius
                        ))
                    }
                case (.hotWater, .hotWater):
                    break
                default:
                    issues.append(.mismatchedValueKind(day: day, minute: slot.startMinute))
                }
            }
            for (minute, count) in minuteCounts where count > 1 {
                issues.append(.duplicateStartMinute(day: day, minute: minute))
            }
        }
        return issues.sorted { lhs, rhs in
            issueSortKey(lhs) < issueSortKey(rhs)
        }
    }

    /// Backend-facing conversion. Returning nil means the draft must remain
    /// local and visible for correction; callers must not fall back to a
    /// partial patch or invented day.
    static func validatedSchedule(for draft: HiveScheduleEditorDraft) -> HiveWeeklySchedule? {
        guard validationIssues(for: draft).isEmpty else { return nil }
        var backendDays: [HiveScheduleDay: [HiveScheduleSlot]] = [:]
        for day in HiveScheduleDay.allCases {
            backendDays[day] = (draft.days[day] ?? []).map {
                HiveScheduleSlot(startMinute: $0.startMinute, value: $0.value)
            }
        }
        return try? HiveWeeklySchedule(
            kind: draft.kind,
            timeZoneIdentifier: draft.timeZoneIdentifier,
            days: backendDays
        )
    }

    static func isDirty(draft: HiveScheduleEditorDraft, original: HiveWeeklySchedule) -> Bool {
        canonicalDays(draftDays: draft.days) != canonicalDays(schedule: original)
    }

    static func changedDays(draft: HiveScheduleEditorDraft, original: HiveWeeklySchedule) -> [HiveScheduleDay] {
        let draftDays = canonicalDays(draftDays: draft.days)
        let originalDays = canonicalDays(schedule: original)
        return HiveScheduleDay.allCases.filter { draftDays[$0] != originalDays[$0] }
    }

    static func resetDraft(from schedule: HiveWeeklySchedule, draft: HiveScheduleEditorDraft) -> HiveScheduleEditorDraft {
        HiveScheduleEditorDraft(
            schedule: schedule,
            minimumHeatingCelsius: draft.minimumHeatingCelsius,
            maximumHeatingCelsius: draft.maximumHeatingCelsius
        )
    }

    static func canAddSlot(to draft: HiveScheduleEditorDraft, day: HiveScheduleDay) -> Bool {
        let used = Set((draft.days[day] ?? []).map(\.startMinute))
        return used.count < 1_440
    }

    /// Editing controls need a concrete `Date` even though schedule truth is
    /// only a wall-clock minute. The reference day is fixed in the *schedule
    /// account* time zone, and the same time zone is applied to the picker in
    /// the view. This keeps `360` truthful as 06:00 for the Hive account rather
    /// than drifting with the iPad's local DST offset. The absolute Date never
    /// leaves presentation/editing glue.
    static func defaultDate(forMinute minute: Int, timeZoneIdentifier: String = "UTC") -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = 2_001
        components.month = 1
        components.day = 2
        components.hour = minute / 60
        components.minute = minute % 60
        return calendar.date(from: components) ?? Date(timeIntervalSince1970: 978_393_600)
    }

    static func minute(from date: Date, timeZoneIdentifier: String = "UTC") -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        return min(max(minute, 0), 1_439)
    }

    private static func updateSlot(
        in draft: inout HiveScheduleEditorDraft,
        day: HiveScheduleDay,
        slotID: UUID,
        mutate: (inout HiveScheduleEditableSlot) -> Void
    ) {
        guard var slots = draft.days[day], let index = slots.firstIndex(where: { $0.id == slotID }) else { return }
        mutate(&slots[index])
        draft.days[day] = slots
    }

    private static func sortDay(in draft: inout HiveScheduleEditorDraft, day: HiveScheduleDay) {
        draft.days[day] = (draft.days[day] ?? []).sorted { lhs, rhs in
            if lhs.startMinute != rhs.startMinute { return lhs.startMinute < rhs.startMinute }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    private static func quantizeHeatingTarget(_ value: Double, draft: HiveScheduleEditorDraft) -> Double {
        guard value.isFinite else { return value }
        let quantized = (value * 2).rounded() / 2
        return min(max(quantized, draft.minimumHeatingCelsius), draft.maximumHeatingCelsius)
    }

    private static func defaultValue(for draft: HiveScheduleEditorDraft) -> HiveScheduleValue {
        switch draft.kind {
        case .heating:
            let midpoint = (draft.minimumHeatingCelsius + draft.maximumHeatingCelsius) / 2
            return .heating(targetCelsius: quantizeHeatingTarget(midpoint, draft: draft))
        case .hotWater:
            return .hotWater(isOn: true)
        }
    }

    /// Prefer half-hour boundaries after the latest existing slot, wrapping at
    /// midnight. If those are exhausted (a pathological but valid dense day),
    /// fall back to the first unused minute. This keeps the common add action
    /// useful without silently collapsing duplicate times.
    private static func nextAvailableStartMinute(usedMinutes: Set<Int>, after latestMinute: Int?) -> Int? {
        guard usedMinutes.count < 1_440 else { return nil }
        let base = ((latestMinute ?? 300) + 60) % 1_440
        // `base` is only a spacing hint. Align upward to a real half-hour
        // boundary before searching; otherwise an unaligned existing slot
        // would make every generated candidate unaligned too.
        let alignmentRemainder = base % 30
        let firstAligned = (base + (alignmentRemainder == 0 ? 0 : 30 - alignmentRemainder)) % 1_440
        for step in 0..<48 {
            let candidate = (firstAligned + step * 30) % 1_440
            if !usedMinutes.contains(candidate) {
                return candidate
            }
        }
        for minute in 0..<1_440 where !usedMinutes.contains(minute) {
            return minute
        }
        return nil
    }

    private static func canonicalDays(draftDays: [HiveScheduleDay: [HiveScheduleEditableSlot]]) -> [HiveScheduleDay: [HiveScheduleSlot]] {
        var result: [HiveScheduleDay: [HiveScheduleSlot]] = [:]
        for day in HiveScheduleDay.allCases {
            result[day] = (draftDays[day] ?? []).map {
                HiveScheduleSlot(startMinute: $0.startMinute, value: $0.value)
            }.sorted { $0.startMinute < $1.startMinute }
        }
        return result
    }

    private static func canonicalDays(schedule: HiveWeeklySchedule) -> [HiveScheduleDay: [HiveScheduleSlot]] {
        var result: [HiveScheduleDay: [HiveScheduleSlot]] = [:]
        for day in HiveScheduleDay.allCases {
            result[day] = (schedule.days[day] ?? []).sorted { $0.startMinute < $1.startMinute }
        }
        return result
    }

    private static func issueSortKey(_ issue: HiveScheduleEditorValidationIssue) -> String {
        let day: HiveScheduleDay
        let minute: Int
        let precedence: Int
        switch issue {
        case .missingDay(let missing):
            day = missing; minute = -2; precedence = 0
        case .emptyDay(let empty):
            day = empty; minute = -1; precedence = 1
        case .invalidStartMinute(let invalidDay, let invalidMinute):
            day = invalidDay; minute = invalidMinute; precedence = 2
        case .duplicateStartMinute(let duplicateDay, let duplicateMinute):
            day = duplicateDay; minute = duplicateMinute; precedence = 3
        case .mismatchedValueKind(let mismatchDay, let mismatchMinute):
            day = mismatchDay; minute = mismatchMinute; precedence = 4
        case .invalidTargetTemperature(let invalidTargetDay, let invalidTargetMinute):
            day = invalidTargetDay; minute = invalidTargetMinute; precedence = 5
        case .targetTemperatureOutOfRange(let rangeDay, let rangeMinute, _, _, _):
            day = rangeDay; minute = rangeMinute; precedence = 6
        }
        let dayIndex = HiveScheduleDay.allCases.firstIndex(of: day) ?? 0
        return String(format: "%02d|%06d|%02d", dayIndex, minute + 2, precedence)
    }
}
