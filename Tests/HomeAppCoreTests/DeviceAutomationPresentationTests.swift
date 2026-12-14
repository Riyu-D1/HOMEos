import Foundation
import HomeCore
import Testing
@testable import HomeAppCore

@Suite("Device automation presentation")
struct DeviceAutomationPresentationTests {

    // MARK: - Formatting

    @Test func clockTimeFormatsInLocaleWithoutTimezoneConversion() {
        let enUS = Locale(identifier: "en_US")
        let enGB = Locale(identifier: "en_GB")
        #expect(DeviceAutomationFormatting.timeText(.clock(hour: 19, minute: 30), locale: enGB) == "19:30")
        let us = DeviceAutomationFormatting.timeText(.clock(hour: 19, minute: 30), locale: enUS)
        #expect(us.contains("7:30"))
    }

    @Test func solarTimesUseBeforeAfterCopy() {
        #expect(DeviceAutomationFormatting.timeText(.sunrise(offsetMinutes: 0)) == "Sunrise")
        #expect(DeviceAutomationFormatting.timeText(.sunset(offsetMinutes: -30)) == "30 min before sunset")
        #expect(DeviceAutomationFormatting.timeText(.sunrise(offsetMinutes: 90)) == "1 h 30 min after sunrise")
    }

    @Test func repeatTextCoversOnceEverydayWeekdaysAndSparseSets() {
        #expect(DeviceAutomationFormatting.repeatText(nil) == "Once")
        #expect(DeviceAutomationFormatting.repeatText(.everyDay) == "Every day")
        #expect(DeviceAutomationFormatting.repeatText(.weekdays) == "Weekdays")
        #expect(DeviceAutomationFormatting.repeatText(.weekend) == "Weekends")
        let sparse = WeekdaySet(bits: WeekdaySet.monday.bits | WeekdaySet.wednesday.bits)
        let text = DeviceAutomationFormatting.repeatText(sparse, locale: Locale(identifier: "en_GB"))
        #expect(text == "Mon, Wed")
    }

    @Test func repeatTextOrdersSundayFirstMatchingWireBits() {
        let sundayTuesday = WeekdaySet(bits: WeekdaySet.sunday.bits | WeekdaySet.tuesday.bits)
        let text = DeviceAutomationFormatting.repeatText(sundayTuesday, locale: Locale(identifier: "en_GB"))
        #expect(text == "Sun, Tue")
    }

    @Test func actionTextLeadsWithPowerAndAcknowledgesExtras() {
        #expect(DeviceAutomationFormatting.actionText(["on": .bool(true)]) == "Turn on")
        #expect(DeviceAutomationFormatting.actionText(["on": .bool(false)]) == "Turn off")
        let rich = DeviceAutomationFormatting.actionText([
            "on": .bool(true),
            "brightness": .number(40),
            "hue": .number(200)
        ])
        #expect(rich.hasPrefix("Turn on · also sets "))
        #expect(rich.contains("brightness"))
        #expect(rich.contains("colour"))
    }

    @Test func durationTextCompoundsUnits() {
        #expect(DeviceAutomationFormatting.durationText(seconds: 0) == "0 s")
        #expect(DeviceAutomationFormatting.durationText(seconds: 45) == "45 s")
        #expect(DeviceAutomationFormatting.durationText(seconds: 90) == "1 min 30 s")
        #expect(DeviceAutomationFormatting.durationText(seconds: 3600) == "1 h")
        #expect(DeviceAutomationFormatting.durationText(seconds: 5400) == "1 h 30 min")
    }

    @Test func countdownRemainingDerivesFromLoadInstantAndClampsAtZero() {
        let loadedAt = Date(timeIntervalSince1970: 1_000)
        #expect(DeviceAutomationFormatting.countdownRemainingSeconds(
            remainingSecondsAtLoad: 300,
            loadedAt: loadedAt,
            now: loadedAt.addingTimeInterval(120)
        ) == 180)
        #expect(DeviceAutomationFormatting.countdownRemainingSeconds(
            remainingSecondsAtLoad: 300,
            loadedAt: loadedAt,
            now: loadedAt.addingTimeInterval(400)
        ) == 0)
    }

    // MARK: - Schedule draft

    @Test func scheduleDraftRoundTripsClockRuleAndPreservesExtraStates() throws {
        let rule = DeviceScheduleRule(
            id: "S1",
            isEnabled: true,
            time: .clock(hour: 7, minute: 30),
            repeatDays: .weekdays,
            desiredStates: ["on": .bool(true), "brightness": .number(40)],
            additionalFields: ["future_field": .string("keep")]
        )
        let draft = try #require(ScheduleRuleDraft(rule: rule))
        #expect(draft.timeKind == .clock)
        #expect(draft.hour == 7)
        #expect(draft.minute == 30)
        #expect(draft.repeatDays == .weekdays)
        #expect(draft.extraDesiredStates == ["brightness": .number(40)])
        let remade = try draft.makeRule()
        #expect(remade.id == "S1")
        #expect(remade.time == .clock(hour: 7, minute: 30))
        #expect(remade.repeatDays == .weekdays)
        #expect(remade.desiredStates == ["on": .bool(true), "brightness": .number(40)])
        #expect(remade.additionalFields == ["future_field": .string("keep")])
    }

    @Test func scheduleDraftConvertsSolarTimesAndEmptyRepeatMeansOnce() throws {
        let rule = DeviceScheduleRule(
            time: .sunset(offsetMinutes: -15),
            repeatDays: nil,
            desiredStates: ["on": .bool(false)]
        )
        let draft = try #require(ScheduleRuleDraft(rule: rule))
        #expect(draft.timeKind == .sunset)
        #expect(draft.solarOffsetMinutes == -15)
        #expect(draft.repeatDays.isEmpty)
        let remade = try draft.makeRule()
        #expect(remade.repeatDays == nil)
        #expect(remade.time == .sunset(offsetMinutes: -15))
    }

    @Test func scheduleDraftRejectsUnsupportedTimesForEditing() {
        let rule = DeviceScheduleRule(
            time: .unsupported(kind: "firmware_v99", minuteOfDay: 100, offsetMinutes: nil),
            desiredStates: ["on": .bool(true)]
        )
        #expect(ScheduleRuleDraft(rule: rule) == nil)
        #expect(ScheduleRuleDraft.isEditable(time: rule.time) == false)
    }

    @Test func scheduleDraftValidationRejectsOutOfRangeSolarOffset() {
        var draft = ScheduleRuleDraft()
        draft.timeKind = .sunrise
        draft.solarOffsetMinutes = 400
        #expect(throws: (any Error).self) {
            try draft.makeRule()
        }
    }

    // MARK: - Away-mode draft

    @Test func awayDraftRoundTripsWindowAndFrequency() throws {
        let rule = DeviceAwayModeRule(
            id: "A1",
            isEnabled: true,
            startTime: .sunset(offsetMinutes: -15),
            endTime: .clock(hour: 23, minute: 30),
            repeatDays: .weekend,
            frequency: 7,
            additionalFields: ["future": .bool(true)]
        )
        let draft = try #require(AwayModeRuleDraft(rule: rule))
        #expect(draft.startTimeKind == .sunset)
        #expect(draft.startSolarOffsetMinutes == -15)
        #expect(draft.endTimeKind == .clock)
        #expect(draft.endHour == 23)
        #expect(draft.frequency == 7)
        let remade = try draft.makeRule()
        #expect(remade.id == "A1")
        #expect(remade.startTime == .sunset(offsetMinutes: -15))
        #expect(remade.endTime == .clock(hour: 23, minute: 30))
        #expect(remade.repeatDays == .weekend)
        #expect(remade.frequency == 7)
        #expect(remade.additionalFields == ["future": .bool(true)])
    }

    @Test func awayDraftRejectsUnsupportedTimes() {
        let rule = DeviceAwayModeRule(
            startTime: .unsupported(kind: "new", minuteOfDay: nil, offsetMinutes: nil),
            endTime: .clock(hour: 22, minute: 0)
        )
        #expect(AwayModeRuleDraft(rule: rule) == nil)
    }

    // MARK: - Countdown draft

    @Test func countdownDraftValidatesPositiveDelayWithinDay() {
        #expect(CountdownTimerDraft(hours: 0, minutes: 0).isValid == false)
        #expect(CountdownTimerDraft(hours: 0, minutes: 30).isValid)
        #expect(CountdownTimerDraft(hours: 24, minutes: 0).isValid)
        #expect(CountdownTimerDraft(hours: 24, minutes: 1).isValid == false)
        #expect(CountdownTimerDraft(hours: 1, minutes: 30).delaySeconds == 5400)
    }

    // MARK: - Row presentation factory

    @Test func scheduleRowsPrecomputeTextAndEditability() {
        let list = DeviceScheduleRuleList(
            isEnabled: true,
            maximumRules: 32,
            rules: [
                DeviceScheduleRule(id: "S1", time: .clock(hour: 7, minute: 30), repeatDays: .everyDay, desiredStates: ["on": .bool(true)]),
                DeviceScheduleRule(id: "S2", time: .unsupported(kind: "x", minuteOfDay: nil, offsetMinutes: nil), desiredStates: ["on": .bool(false)])
            ]
        )
        let rows = DeviceAutomationPresentationFactory.scheduleRows(list, locale: Locale(identifier: "en_GB"))
        #expect(rows.count == 2)
        #expect(rows[0].timeText == "07:30")
        #expect(rows[0].repeatText == "Every day")
        #expect(rows[0].actionText == "Turn on")
        #expect(rows[0].canEdit)
        #expect(rows[1].canEdit == false)
    }
}
