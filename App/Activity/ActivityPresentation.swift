import Foundation
import HomeCore

/// Whether an event can be treated as durable activity history.
///
/// `HomeController.recentEvents(limit:)` is the durable feed. The live event
/// stream can additionally carry invalidations which are useful for refreshing
/// snapshots but are intentionally not persisted as history. The mapper keeps
/// those categories separate rather than silently presenting invalidations as
/// durable user activity.
enum ActivityEventDisposition: String, Equatable, Sendable {
    case durableHistory
    case liveOnlyInvalidation
}

enum ActivityRowTone: String, Equatable, Sendable {
    case neutral
    case information
    case success
    case warning
    case critical
}

/// A fully prepared row. Relative time and copy are resolved during mapping,
/// not in `body`, so the timeline needs no per-row timers or formatters.
struct ActivityRowPresentation: Identifiable, Equatable, Sendable {
    var id: UUID
    var kind: HomeEventKind
    var title: String
    var detail: String?
    var timeText: String
    var symbolName: String
    var tone: ActivityRowTone
    var accessibilityLabel: String
}

struct ActivitySectionPresentation: Identifiable, Equatable, Sendable {
    var id: Date
    var title: String
    var rows: [ActivityRowPresentation]
}

enum ActivityTimelineContent: Equatable, Sendable {
    case empty(title: String, message: String)
    case error(title: String, message: String)
    case sections([ActivitySectionPresentation])
}

struct ActivityTimelineModel: Equatable, Sendable {
    var content: ActivityTimelineContent
    var liveOnlyInvalidationCount: Int

    var showsLiveOnlyInvalidationNotice: Bool {
        liveOnlyInvalidationCount > 0
    }

    static let liveOnlyInvalidationNotice = "Current device updates refresh the dashboard but aren’t saved in this history."
}

/// Pure presentation mapping for already-loaded activity events.
///
/// The mapper never fetches events, subscribes to streams or claims realtime
/// delivery. Sorting is stable for equal timestamps by retaining the input
/// order of those rows; groups are emitted in first-sorted-day order rather
/// than by hashing a dictionary.
enum ActivityPresentationMapper {

    /// Contract-defined live-only invalidations: `deviceUpdated`,
    /// `deviceStateChanged` and `loadingStateChanged`. They refresh snapshots;
    /// they are not durable activity history.
    static let liveOnlyInvalidationKinds: Set<HomeEventKind> = [
        .deviceUpdated,
        .deviceStateChanged,
        .loadingStateChanged
    ]

    static func disposition(for kind: HomeEventKind) -> ActivityEventDisposition {
        liveOnlyInvalidationKinds.contains(kind) ? .liveOnlyInvalidation : .durableHistory
    }

    static func makeModel(
        events: [HomeEvent],
        referenceDate: Date,
        calendar: Calendar = .current,
        locale: Locale = .current,
        loadFailed: Bool = false
    ) -> ActivityTimelineModel {
        let liveOnlyCount = events.reduce(0) { count, event in
            count + (disposition(for: event.kind) == .liveOnlyInvalidation ? 1 : 0)
        }

        if loadFailed {
            return ActivityTimelineModel(
                content: .error(
                    title: "Activity couldn’t be loaded",
                    message: "Try again. If it continues, check integration status in Settings."
                ),
                liveOnlyInvalidationCount: liveOnlyCount
            )
        }

        let durableEvents = events.filter { disposition(for: $0.kind) == .durableHistory }
        guard !durableEvents.isEmpty else {
            return ActivityTimelineModel(
                content: .empty(
                    title: "No activity yet",
                    message: "Activity appears here after integrations, rooms, commands or household events are recorded."
                ),
                liveOnlyInvalidationCount: liveOnlyCount
            )
        }

        // Swift's sort is not documented as stable. Carry the input index so
        // equal timestamps retain their input order deterministically.
        let ordered = durableEvents.enumerated().sorted { left, right in
            if left.element.occurredAt != right.element.occurredAt {
                return left.element.occurredAt > right.element.occurredAt
            }
            return left.offset < right.offset
        }

        let datePresenter = ActivitySectionDatePresenter(calendar: calendar, locale: locale, referenceDate: referenceDate)
        var sections: [ActivitySectionPresentation] = []
        var currentDay: Date?
        var currentRows: [ActivityRowPresentation] = []

        func flushCurrentSection() {
            guard let day = currentDay, !currentRows.isEmpty else { return }
            sections.append(ActivitySectionPresentation(
                id: day,
                title: datePresenter.title(for: day),
                rows: currentRows
            ))
            currentRows = []
        }

        for pair in ordered {
            let event = pair.element
            let day = calendar.startOfDay(for: event.occurredAt)
            if currentDay == nil {
                currentDay = day
            } else if currentDay != day {
                flushCurrentSection()
                currentDay = day
            }
            currentRows.append(makeRow(event: event, referenceDate: referenceDate))
        }
        flushCurrentSection()

        return ActivityTimelineModel(
            content: .sections(sections),
            liveOnlyInvalidationCount: liveOnlyCount
        )
    }

    static func makeRow(event: HomeEvent, referenceDate: Date) -> ActivityRowPresentation {
        let rawSummary = event.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawSummary.isEmpty
            ? fallbackTitle(for: event.kind)
            : SafeDisplayText.concise(rawSummary, maximumLength: 220)
        let timeText = coarseRelativeTimeText(occurredAt: event.occurredAt, referenceDate: referenceDate)
        let detail = detailText(for: event.kind)
        let labelParts = [title, detail, timeText].compactMap { $0 }.filter { !$0.isEmpty }
        return ActivityRowPresentation(
            id: event.id,
            kind: event.kind,
            title: title,
            detail: detail,
            timeText: timeText,
            symbolName: symbolName(for: event.kind),
            tone: tone(for: event.kind),
            accessibilityLabel: labelParts.joined(separator: ", ")
        )
    }

    /// Coarse relative copy resolved once when history is mapped. There is no
    /// live countdown or per-row timer; a new snapshot/mapping pass is the only
    /// thing that refreshes the text.
    static func coarseRelativeTimeText(occurredAt: Date, referenceDate: Date) -> String {
        let seconds = max(0, referenceDate.timeIntervalSince(occurredAt))
        if seconds < 45 {
            return "Just now"
        }

        let minute: TimeInterval = 60
        let hour: TimeInterval = 3_600
        let day: TimeInterval = 86_400

        if seconds < hour {
            let minutes = max(1, Int((seconds / minute).rounded()))
            if minutes >= 60 { return "1 hr ago" }
            return minutes == 1 ? "1 min ago" : "\(minutes) min ago"
        }
        if seconds < day {
            let hours = max(1, Int((seconds / hour).rounded()))
            if hours >= 24 { return "1 day ago" }
            return hours == 1 ? "1 hr ago" : "\(hours) hr ago"
        }
        if seconds < 7 * day {
            let days = max(1, Int((seconds / day).rounded()))
            if days >= 7 { return "1 wk ago" }
            return days == 1 ? "1 day ago" : "\(days) days ago"
        }
        if seconds < 30 * day {
            let weeks = max(1, Int((seconds / (7 * day)).rounded()))
            return weeks == 1 ? "1 wk ago" : "\(weeks) wk ago"
        }
        return "Over a month ago"
    }

    private static func fallbackTitle(for kind: HomeEventKind) -> String {
        switch kind {
        case .deviceAdded: return "New device added"
        case .deviceUpdated: return "Device updated"
        case .deviceRemoved: return "Device removed"
        case .deviceStateChanged: return "Device state changed"
        case .adapterHealthChanged: return "Integration status changed"
        case .integrationAdded: return "Integration added"
        case .integrationUpdated: return "Integration updated"
        case .integrationRemoved: return "Integration removed"
        case .roomAdded: return "Room added"
        case .roomUpdated: return "Room updated"
        case .roomRemoved: return "Room removed"
        case .loadingStateChanged: return "Backend work changed"
        case .commandAccepted: return "Command sent"
        case .commandCompleted: return "Command completed"
        case .commandFailed: return "Command failed"
        case .ringMotion: return "Motion detected"
        case .ringDing: return "Doorbell ding detected"
        case .aiConfirmationRequested: return "AI approval requested"
        case .aiConfirmationApproved: return "AI proposal approved"
        case .aiConfirmationRejected: return "AI proposal rejected"
        case .aiConfirmationExpired: return "AI proposal expired"
        case .diagnostic: return "HOMEos diagnostic"
        }
    }

    private static func detailText(for kind: HomeEventKind) -> String? {
        switch kind {
        case .ringMotion, .ringDing:
            return "Ring history can be delayed."
        case .commandFailed:
            return "Review the device state before trying again."
        case .aiConfirmationExpired:
            return "Expired proposals can’t be approved."
        default:
            return nil
        }
    }

    private static func symbolName(for kind: HomeEventKind) -> String {
        switch kind {
        case .deviceRemoved, .integrationRemoved, .roomRemoved:
            return "trash"
        case .adapterHealthChanged:
            return SymbolCatalog.status.information.activeName
        case .deviceAdded, .integrationAdded, .roomAdded:
            return SymbolCatalog.status.add.activeName
        case .integrationUpdated:
            return SymbolCatalog.status.settings.activeName
        case .roomUpdated:
            return "house"
        case .commandAccepted:
            return SymbolCatalog.status.staleHistoryDelayed.activeName
        case .commandCompleted:
            return SymbolCatalog.status.readySuccess.activeName
        case .commandFailed:
            return SymbolCatalog.status.criticalUnsupported.activeName
        case .ringMotion:
            return SymbolCatalog.spec(for: .motionEvents).activeName
        case .ringDing:
            return SymbolCatalog.spec(for: .dingEvents).activeName
        case .aiConfirmationRequested:
            return SymbolCatalog.spec(for: .lightEffect).activeName
        case .aiConfirmationApproved:
            return SymbolCatalog.status.readySuccess.activeName
        case .aiConfirmationRejected:
            return "xmark.circle.fill"
        case .aiConfirmationExpired:
            return SymbolCatalog.status.staleHistoryDelayed.activeName
        case .diagnostic:
            return SymbolCatalog.status.information.activeName
        case .deviceUpdated, .deviceStateChanged, .loadingStateChanged:
            // Live-only rows are filtered before presentation. This fallback
            // keeps the mapping total if a future caller asks for a row directly.
            return SymbolCatalog.status.refresh.activeName
        }
    }

    private static func tone(for kind: HomeEventKind) -> ActivityRowTone {
        switch kind {
        case .commandFailed:
            return .critical
        case .deviceRemoved, .integrationRemoved, .roomRemoved, .aiConfirmationExpired:
            return .warning
        case .commandCompleted, .deviceAdded, .integrationAdded, .roomAdded, .aiConfirmationApproved:
            return .success
        case .ringMotion, .ringDing, .aiConfirmationRequested, .diagnostic, .adapterHealthChanged:
            return .information
        default:
            return .neutral
        }
    }
}

/// Section titles are produced once during mapping. The two formatters are
/// scoped to a mapping pass, never constructed per row in a SwiftUI `body`.
private struct ActivitySectionDatePresenter {
    let referenceDay: Date
    let yesterday: Date?
    let sameYearFormatter: DateFormatter
    let otherYearFormatter: DateFormatter
    let calendar: Calendar

    init(calendar: Calendar, locale: Locale, referenceDate: Date) {
        self.calendar = calendar
        self.referenceDay = calendar.startOfDay(for: referenceDate)
        self.yesterday = calendar.date(byAdding: .day, value: -1, to: referenceDay)

        let sameYear = DateFormatter()
        sameYear.calendar = calendar
        sameYear.timeZone = calendar.timeZone
        sameYear.locale = locale
        sameYear.dateFormat = "EEEE, MMMM d"
        self.sameYearFormatter = sameYear

        let otherYear = DateFormatter()
        otherYear.calendar = calendar
        otherYear.timeZone = calendar.timeZone
        otherYear.locale = locale
        otherYear.dateFormat = "EEEE, MMMM d, yyyy"
        self.otherYearFormatter = otherYear
    }

    func title(for day: Date) -> String {
        if calendar.isDate(day, inSameDayAs: referenceDay) {
            return "Today"
        }
        if let yesterday, calendar.isDate(day, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let dayYear = calendar.component(.year, from: day)
        let referenceYear = calendar.component(.year, from: referenceDay)
        return (dayYear == referenceYear ? sameYearFormatter : otherYearFormatter).string(from: day)
    }
}
