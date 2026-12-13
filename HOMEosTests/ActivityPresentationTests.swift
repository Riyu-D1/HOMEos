import Testing
import Foundation
import HomeCore
@testable import HOMEos

/// Pure presentation tests for durable activity grouping/order, live-only
/// invalidation separation, coarse non-timer time copy, delayed Ring history
/// copy, empty/error states and defensive secret redaction.
struct ActivityPresentationTests {

    private let referenceDate = Date(timeIntervalSince1970: 1_749_988_800) // 2025-06-15 12:00:00 UTC

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private let posixLocale = Locale(identifier: "en_US_POSIX")

    private func event(
        _ kind: HomeEventKind,
        summary: String,
        secondsAgo: TimeInterval,
        id: String = "00000000-0000-0000-0000-000000000001"
    ) -> HomeEvent {
        HomeEvent(
            id: UUID(uuidString: id)!,
            kind: kind,
            occurredAt: referenceDate.addingTimeInterval(-secondsAgo),
            summary: summary
        )
    }

    // MARK: Live-only invalidation separation

    @Test func liveOnlyInvalidationKindsMatchFrontendContract() {
        #expect(ActivityPresentationMapper.liveOnlyInvalidationKinds == [.deviceUpdated, .deviceStateChanged, .loadingStateChanged])
        #expect(ActivityPresentationMapper.disposition(for: .deviceUpdated) == .liveOnlyInvalidation)
        #expect(ActivityPresentationMapper.disposition(for: .deviceStateChanged) == .liveOnlyInvalidation)
        #expect(ActivityPresentationMapper.disposition(for: .loadingStateChanged) == .liveOnlyInvalidation)
        #expect(ActivityPresentationMapper.disposition(for: .commandCompleted) == .durableHistory)
        #expect(ActivityPresentationMapper.disposition(for: .ringMotion) == .durableHistory)
    }

    @Test func liveOnlyEventsAreNotPresentedAsDurableRows() {
        let model = ActivityPresentationMapper.makeModel(
            events: [
                event(.deviceUpdated, summary: "Device updated: Lamp", secondsAgo: 1),
                event(.deviceStateChanged, summary: "State changed: Lamp", secondsAgo: 2),
                event(.loadingStateChanged, summary: "Backend work in progress", secondsAgo: 3),
                event(.commandCompleted, summary: "Lamp turned off", secondsAgo: 4)
            ],
            referenceDate: referenceDate,
            calendar: utcCalendar,
            locale: posixLocale
        )

        #expect(model.liveOnlyInvalidationCount == 3)
        #expect(model.showsLiveOnlyInvalidationNotice)
        guard case .sections(let sections) = model.content else {
            Issue.record("Expected durable activity sections")
            return
        }
        let rows = sections.flatMap(\.rows)
        #expect(rows.count == 1)
        #expect(rows[0].kind == .commandCompleted)
        #expect(rows.contains { $0.kind == .deviceUpdated || $0.kind == .deviceStateChanged || $0.kind == .loadingStateChanged } == false)
        #expect(ActivityTimelineModel.liveOnlyInvalidationNotice.contains("aren’t saved"))
        #expect(ActivityTimelineModel.liveOnlyInvalidationNotice.contains("realtime") == false)
    }

    @Test func onlyLiveOnlyInputProducesHonestEmptyHistoryNotRealtimeCopy() {
        let model = ActivityPresentationMapper.makeModel(
            events: [
                event(.deviceStateChanged, summary: "State changed", secondsAgo: 1),
                event(.loadingStateChanged, summary: "Busy", secondsAgo: 2)
            ],
            referenceDate: referenceDate,
            calendar: utcCalendar,
            locale: posixLocale
        )

        guard case .empty(let title, let message) = model.content else {
            Issue.record("Expected empty durable history")
            return
        }
        #expect(title == "No activity yet")
        #expect(message.contains("Activity appears here"))
        #expect(model.liveOnlyInvalidationCount == 2)
    }

    // MARK: Grouping, stable ordering and coarse time

    @Test func durableEventsGroupByDayInDescendingOrder() {
        let model = ActivityPresentationMapper.makeModel(
            events: [
                event(.roomAdded, summary: "Room added: Kitchen", secondsAgo: 86_400, id: "00000000-0000-0000-0000-000000000003"),
                event(.commandCompleted, summary: "Newest command", secondsAgo: 30, id: "00000000-0000-0000-0000-000000000001"),
                event(.ringMotion, summary: "Motion at Front Door", secondsAgo: 3_600, id: "00000000-0000-0000-0000-000000000002")
            ],
            referenceDate: referenceDate,
            calendar: utcCalendar,
            locale: posixLocale
        )

        guard case .sections(let sections) = model.content else {
            Issue.record("Expected sections")
            return
        }
        #expect(sections.count == 2)
        #expect(sections[0].title == "Today")
        #expect(sections[1].title == "Yesterday")
        #expect(sections[0].rows.map(\.title) == ["Newest command", "Motion at Front Door"])
        #expect(sections[0].rows[0].timeText == "Just now")
        #expect(sections[0].rows[1].timeText == "1 hr ago")
    }

    @Test func equalTimestampsRetainInputOrderStably() {
        let firstInput = event(.diagnostic, summary: "First input tie", secondsAgo: 60, id: "00000000-0000-0000-0000-000000000001")
        let secondInput = event(.diagnostic, summary: "Second input tie", secondsAgo: 60, id: "00000000-0000-0000-0000-000000000002")
        let model = ActivityPresentationMapper.makeModel(
            events: [secondInput, firstInput],
            referenceDate: referenceDate,
            calendar: utcCalendar,
            locale: posixLocale
        )

        guard case .sections(let sections) = model.content else {
            Issue.record("Expected sections")
            return
        }
        #expect(sections.count == 1)
        #expect(sections[0].rows.map(\.title) == ["Second input tie", "First input tie"])
        #expect(sections[0].rows.map(\.id) == [secondInput.id, firstInput.id])
    }

    @Test func olderSectionTitleUsesInjectedCalendarAndLocale() {
        let older = HomeEvent(
            kind: .integrationAdded,
            occurredAt: Date(timeIntervalSince1970: 1_749_729_600), // 2025-06-12 12:00:00 UTC
            summary: "Integration added: Hive"
        )
        let model = ActivityPresentationMapper.makeModel(
            events: [older],
            referenceDate: referenceDate,
            calendar: utcCalendar,
            locale: posixLocale
        )
        guard case .sections(let sections) = model.content else {
            Issue.record("Expected sections")
            return
        }
        #expect(sections.count == 1)
        #expect(sections[0].title == "Thursday, June 12")
    }

    @Test func coarseRelativeTimesAreBoundedAndDoNotNeedTimers() {
        let cases: [(TimeInterval, String)] = [
            (0, "Just now"),
            (44, "Just now"),
            (45, "1 min ago"),
            (90, "2 min ago"),
            (3_599, "1 hr ago"),
            (3_600, "1 hr ago"),
            (5_400, "2 hr ago"),
            (86_399, "1 day ago"),
            (86_400, "1 day ago"),
            (172_800, "2 days ago"),
            (7 * 86_400, "1 wk ago"),
            (30 * 86_400, "Over a month ago")
        ]
        for (secondsAgo, expected) in cases {
            #expect(ActivityPresentationMapper.coarseRelativeTimeText(
                occurredAt: referenceDate.addingTimeInterval(-secondsAgo),
                referenceDate: referenceDate
            ) == expected)
        }
    }

    @Test func futureClockSkewDoesNotProduceNegativeRelativeTime() {
        #expect(ActivityPresentationMapper.coarseRelativeTimeText(
            occurredAt: referenceDate.addingTimeInterval(120),
            referenceDate: referenceDate
        ) == "Just now")
    }

    // MARK: Truthful event copy

    @Test func ringRowsCarryDelayedHistoryCopyAndNeverClaimRealtime() {
        for kind in [HomeEventKind.ringMotion, .ringDing] {
            let row = ActivityPresentationMapper.makeRow(
                event: event(kind, summary: kind == .ringMotion ? "Motion at Front Door" : "Ding at Front Door", secondsAgo: 120),
                referenceDate: referenceDate
            )
            #expect(row.detail == "Ring history can be delayed.")
            #expect(row.detail?.lowercased().contains("realtime") == false)
            #expect(row.accessibilityLabel.contains("Ring history can be delayed."))
        }
    }

    @Test func commandFailureHasActionableNextStep() {
        let row = ActivityPresentationMapper.makeRow(
            event: event(.commandFailed, summary: "Couldn’t turn on Kitchen Lamp", secondsAgo: 60),
            referenceDate: referenceDate
        )
        #expect(row.tone == .critical)
        #expect(row.detail == "Review the device state before trying again.")
    }

    @Test func summariesNormalizeWhitespaceWithoutChangingMeaning() {
        let row = ActivityPresentationMapper.makeRow(
            event: event(.diagnostic, summary: "  Refresh failed\nfor   Hive  ", secondsAgo: 60),
            referenceDate: referenceDate
        )
        #expect(row.title == "Refresh failed for Hive")
    }

    // MARK: Empty/error states and secret safety

    @Test func emptyAndErrorModelsHaveConciseNextStepCopy() {
        let empty = ActivityPresentationMapper.makeModel(events: [], referenceDate: referenceDate)
        guard case .empty(let emptyTitle, let emptyMessage) = empty.content else {
            Issue.record("Expected empty model")
            return
        }
        #expect(emptyTitle == "No activity yet")
        #expect(emptyMessage.contains("household events"))

        let failed = ActivityPresentationMapper.makeModel(events: [], referenceDate: referenceDate, loadFailed: true)
        guard case .error(let errorTitle, let errorMessage) = failed.content else {
            Issue.record("Expected error model")
            return
        }
        #expect(errorTitle == "Activity couldn’t be loaded")
        #expect(errorMessage.contains("Try again"))
        #expect(errorMessage.contains("Settings"))
    }

    @Test func activitySummaryDoesNotEchoProviderKeysEndpointsOrTokens() {
        let secret = "api_key=sk-testsecret123456 endpoint=https://provider.example/internal?token=abc123 authorization=Bearer very-secret-token"
        let row = ActivityPresentationMapper.makeRow(
            event: event(.diagnostic, summary: "Refresh failed \(secret)", secondsAgo: 60),
            referenceDate: referenceDate
        )

        #expect(row.title.contains("sk-testsecret123456") == false)
        #expect(row.title.contains("https://provider.example") == false)
        #expect(row.title.contains("very-secret-token") == false)
        #expect(row.accessibilityLabel.contains("sk-testsecret123456") == false)
    }
}
