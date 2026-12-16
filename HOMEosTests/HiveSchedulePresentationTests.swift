import Foundation
import HomeCore
import Testing
@testable import HOMEos

struct HiveSchedulePresentationTests {
    @Test("Read-only sample schedules are complete valid seven-day fixtures")
    func sampleSchedulesAreComplete() throws {
        let heating = try HiveScheduleSampleData.heatingSchedule.validated()
        let hotWater = try HiveScheduleSampleData.hotWaterSchedule.validated()

        #expect(heating.kind == .heating)
        #expect(hotWater.kind == .hotWater)
        #expect(heating.days.count == 7)
        #expect(hotWater.days.count == 7)
        #expect(HiveScheduleDay.allCases.allSatisfy { !(heating.days[$0]?.isEmpty ?? true) })
        #expect(HiveScheduleDay.allCases.allSatisfy { !(hotWater.days[$0]?.isEmpty ?? true) })
    }

    private func fixedDate(
        year: Int = 2025,
        month: Int = 6,
        day: Int = 2,
        hour: Int = 10,
        minute: Int = 0,
        timeZoneIdentifier: String = "Europe/London"
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneIdentifier)!
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }

    @Test("Full-week presentation exposes all seven days and exact slot rows")
    func fullWeekRows() {
        let schedule = makeHiveScheduleTestFixture(timeZoneIdentifier: "Europe/London", weekdayBaseMinute: 360)
        let presentation = HiveSchedulePresentationFactory.makePresentation(
            schedule: schedule,
            modeContext: .scheduleModeActive(modeTitle: "Schedule"),
            now: fixedDate(),
            loadedAt: fixedDate(),
            locale: Locale(identifier: "en_GB")
        )

        #expect(presentation.days.count == 7)
        #expect(presentation.slotCount == 14)
        #expect(presentation.days.map(\.day) == HiveScheduleDay.allCases)
        #expect(presentation.days.first?.slots.map(\.minute) == [360, 1_080])
        #expect(presentation.timeZoneCopy.contains("Europe/London"))
        #expect(presentation.days.first?.slots.first?.valueText.contains("°C") == true)
    }

    @Test("Now-next-later rows are schedule arithmetic and disclose inactive mode")
    func progressionAndModeHonesty() throws {
        let schedule = makeHiveScheduleTestFixture(timeZoneIdentifier: "Europe/London", weekdayBaseMinute: 360)
        let presentation = HiveSchedulePresentationFactory.makePresentation(
            schedule: schedule,
            modeContext: .scheduleModeInactive(modeTitle: "Manual"),
            now: fixedDate(hour: 10),
            loadedAt: fixedDate(hour: 10),
            locale: Locale(identifier: "en_GB")
        )

        let progression = try #require(presentation.progression)
        #expect(progression.rows.map(\.relationship) == [.now, .next, .later])
        #expect(progression.rows.first?.dayTitle == "Monday")
        #expect(progression.rows.allSatisfy { $0.detailText.hasPrefix("Ends ") })
        #expect(progression.rows.allSatisfy { !$0.detailText.contains("Active") && !$0.detailText.contains("Runs") })
        #expect(progression.modeExplanation.contains("not following these slots") == true)
        #expect(progression.modeExplanation.contains("shown check time") == true)
        #expect(!progression.modeExplanation.contains("when opened"))
        #expect(progression.modeExplanation.contains("does not update continuously") == true)
        #expect(progression.generatedAtText.contains("poll-derived") == true)
    }

    @Test("Offline or unreachable devices never turn schedule arithmetic into behavioural proof")
    func progressionAvailabilityHonesty() {
        let device = makeDeviceDetailFixture(
            name: "Offline thermostat",
            capabilities: [.thermostat(ThermostatCapability())],
            values: [.thermostatMode: .string(ThermostatMode.schedule.rawValue)],
            connectivity: .offline,
            isReachable: false,
            integrationID: "hive.main"
        )

        let context = HiveScheduleModeContext.make(device: device, kind: .heating)

        #expect(context == .deviceUnavailable(modeTitle: "Schedule"))
        #expect(context.explanatoryCopy.contains("not proof of current behaviour"))
        #expect(context.explanatoryCopy.contains("online and reachable"))
    }

    @Test("Review rows classify added, removed, changed and unchanged slots exactly")
    func reviewClassification() throws {
        let original = makeHiveScheduleTestFixture(weekdayBaseMinute: 360, targetCelsius: 20)
        var replacementDays = original.days
        replacementDays[.monday] = [
            HiveScheduleSlot(startMinute: 300, value: .heating(targetCelsius: 19)),
            HiveScheduleSlot(startMinute: 360, value: .heating(targetCelsius: 21)),
            HiveScheduleSlot(startMinute: 1_080, value: .heating(targetCelsius: 16))
        ]
        var originalDays = original.days
        originalDays[.monday] = [
            HiveScheduleSlot(startMinute: 360, value: .heating(targetCelsius: 20)),
            HiveScheduleSlot(startMinute: 720, value: .heating(targetCelsius: 18)),
            HiveScheduleSlot(startMinute: 1_080, value: .heating(targetCelsius: 16))
        ]
        let originalExact = try HiveWeeklySchedule(kind: .heating, timeZoneIdentifier: "Europe/London", days: originalDays)
        let replacement = try HiveWeeklySchedule(kind: .heating, timeZoneIdentifier: "Europe/London", days: replacementDays)

        let review = HiveSchedulePresentationFactory.makeReviewPresentation(
            original: originalExact,
            replacement: replacement,
            locale: Locale(identifier: "en_GB")
        )

        #expect(review.summary.addedCount == 1)
        #expect(review.summary.removedCount == 1)
        #expect(review.summary.valueChangedCount == 1)
        #expect(review.summary.changedDays == [.monday])
        let monday = try #require(review.days.first { $0.day == .monday })
        #expect(monday.rows.map(\.changeKind) == [.added, .valueChanged, .removed, .unchanged])
        #expect(monday.rows.map(\.minute) == [300, 360, 720, 1_080])
        #expect(monday.rows[1].originalValueText == "20.0°C")
        #expect(monday.rows[1].replacementValueText == "21.0°C")
        #expect(monday.rows[1].accessibilityText.contains("changing from 20.0°C to 21.0°C"))
        #expect(monday.rows[2].accessibilityText.contains("confirmed 18.0°C removed"))
    }

    @Test("Destructive confirmation names the device and exact whole-week consequence")
    func confirmationCopy() throws {
        let original = makeHiveScheduleTestFixture(targetCelsius: 20)
        var replacementDays = original.days
        replacementDays[.monday] = [
            HiveScheduleSlot(startMinute: 360, value: .heating(targetCelsius: 21)),
            HiveScheduleSlot(startMinute: 1_080, value: .heating(targetCelsius: 16))
        ]
        let replacement = try HiveWeeklySchedule(kind: .heating, timeZoneIdentifier: "Europe/London", days: replacementDays)

        let confirmation = HiveSchedulePresentationFactory.makeConfirmation(
            deviceName: "Hall thermostat",
            original: original,
            replacement: replacement,
            locale: Locale(identifier: "en_GB")
        )

        #expect(confirmation.title == "Replace heating schedule?")
        #expect(confirmation.message.contains("Hall thermostat"))
        #expect(confirmation.message.contains("entire seven-day"))
        #expect(confirmation.message.contains("week most recently confirmed by HOMEos contains 14 slots"))
        #expect(confirmation.message.contains("replacement contains 14 slots"))
        #expect(confirmation.message.contains("not a merge"))
        #expect(confirmation.message.contains("requires an exact match"))
        #expect(confirmation.message.contains("1 value changed"))
        #expect(confirmation.actionTitle == "Replace schedule")
    }

    @Test("Validation copy explains the exact day and duplicate start rather than dumping adapter errors")
    func validationIssueCopy() {
        let issues: [HiveScheduleEditorValidationIssue] = [
            .duplicateStartMinute(day: .tuesday, minute: 360),
            .emptyDay(.friday)
        ]

        let rows = HiveSchedulePresentationFactory.validationIssuePresentations(
            for: issues,
            timeZoneIdentifier: "Europe/London",
            locale: Locale(identifier: "en_GB")
        )

        #expect(rows.count == 2)
        #expect(rows.contains { $0.message.contains("Tuesday") && $0.message.contains("more than one slot") })
        #expect(rows.contains { $0.message.contains("Friday") && $0.message.contains("no slots") })
    }
}
