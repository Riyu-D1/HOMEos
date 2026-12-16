import Foundation
import HomeCore
import Testing
@testable import HOMEos

struct HiveScheduleEditingReducerTests {
    @Test("A complete valid fixture converts back to an exact whole-week schedule")
    func validRoundTrip() {
        let original = makeHiveScheduleTestFixture()
        let draft = HiveScheduleEditorDraft(schedule: original)

        #expect(HiveScheduleEditingReducer.validationIssues(for: draft).isEmpty)
        #expect(HiveScheduleEditingReducer.validatedSchedule(for: draft) == original)
        #expect(!HiveScheduleEditingReducer.isDirty(draft: draft, original: original))
    }

    @Test("Heating target edits quantize to half degrees and clamp to the product range")
    func heatingTargetQuantizationAndClamping() throws {
        let original = makeHiveScheduleTestFixture(targetCelsius: 20.0)
        var draft = HiveScheduleEditorDraft(schedule: original, minimumHeatingCelsius: 5, maximumHeatingCelsius: 32)
        let slotID = try #require(draft.days[.monday]?.first?.id)

        draft = HiveScheduleEditingReducer.reduce(
            draft,
            event: .updateHeatingTarget(day: .monday, slotID: slotID, targetCelsius: 20.26)
        )
        guard case .heating(let quantized)? = draft.days[.monday]?.first?.value else {
            Issue.record("Expected a heating value after editing")
            return
        }
        #expect(quantized == 20.5)

        draft = HiveScheduleEditingReducer.reduce(
            draft,
            event: .updateHeatingTarget(day: .monday, slotID: slotID, targetCelsius: 99)
        )
        guard case .heating(let clamped)? = draft.days[.monday]?.first?.value else {
            Issue.record("Expected a heating value after clamping")
            return
        }
        #expect(clamped == 32)
    }

    @Test("Start times remain unique-editable identities so duplicates are visible and correctable")
    func duplicateStartsAreValidatedRatherThanCollapsed() throws {
        let original = makeHiveScheduleTestFixture()
        var draft = HiveScheduleEditorDraft(schedule: original)
        let slots = try #require(draft.days[.monday])
        #expect(slots.count >= 2)
        let duplicateMinute = slots[0].startMinute

        draft = HiveScheduleEditingReducer.reduce(
            draft,
            event: .updateStartMinute(day: .monday, slotID: slots[1].id, minute: duplicateMinute)
        )

        let issues = HiveScheduleEditingReducer.validationIssues(for: draft)
        #expect(issues.contains(.duplicateStartMinute(day: .monday, minute: duplicateMinute)))
        #expect(HiveScheduleEditingReducer.validatedSchedule(for: draft) == nil)
        #expect((draft.days[.monday] ?? []).count == slots.count)
    }

    @Test("Removing every slot produces an empty-day validation issue and no backend conversion")
    func emptyDayIsInvalid() {
        let original = makeHiveScheduleTestFixture()
        var draft = HiveScheduleEditorDraft(schedule: original)
        for slot in draft.days[.tuesday] ?? [] {
            draft = HiveScheduleEditingReducer.reduce(
                draft,
                event: .removeSlot(day: .tuesday, slotID: slot.id)
            )
        }

        #expect(HiveScheduleEditingReducer.validationIssues(for: draft).contains(.emptyDay(.tuesday)))
        #expect(HiveScheduleEditingReducer.validatedSchedule(for: draft) == nil)
    }

    @Test("Copying a day replaces only the target draft day and generates fresh row identities")
    func copyDay() {
        let original = makeHiveScheduleTestFixture()
        var draft = HiveScheduleEditorDraft(schedule: original)
        let mondayIDs = Set((draft.days[.monday] ?? []).map(\.id))

        draft = HiveScheduleEditingReducer.reduce(
            draft,
            event: .copyDay(source: .monday, target: .saturday)
        )

        let mondaySlots = (draft.days[.monday] ?? []).map { HiveScheduleSlot(startMinute: $0.startMinute, value: $0.value) }
        let saturdayEditable = draft.days[.saturday] ?? []
        let saturdaySlots = saturdayEditable.map { HiveScheduleSlot(startMinute: $0.startMinute, value: $0.value) }
        #expect(saturdaySlots == mondaySlots)
        #expect(Set(saturdayEditable.map(\.id)).isDisjoint(with: mondayIDs))
        #expect(HiveScheduleEditingReducer.changedDays(draft: draft, original: original) == [.saturday])
    }

    @Test("Adding a slot chooses a unique half-hour start after the latest existing slot")
    func addSlotChoosesUniqueHalfHourStart() {
        let original = makeHiveScheduleTestFixture()
        var draft = HiveScheduleEditorDraft(schedule: original)
        let existing = Set((draft.days[.monday] ?? []).map(\.startMinute))

        draft = HiveScheduleEditingReducer.reduce(draft, event: .addSlot(day: .monday))

        let minutes = (draft.days[.monday] ?? []).map(\.startMinute)
        let added = minutes.filter { !existing.contains($0) }
        #expect(added.count == 1)
        #expect((added.first ?? 0) % 30 == 0)
        #expect(Set(minutes).count == minutes.count)
    }

    @Test("Adding after an unaligned existing slot still chooses a half-hour boundary")
    func addSlotAfterUnalignedExistingSlotRoundsToHalfHour() throws {
        let original = makeHiveScheduleTestFixture()
        var draft = HiveScheduleEditorDraft(schedule: original)
        let latestSlot = try #require(
            (draft.days[.monday] ?? []).first { $0.startMinute == 1_080 }
        )
        draft = HiveScheduleEditingReducer.reduce(
            draft,
            event: .updateStartMinute(day: .monday, slotID: latestSlot.id, minute: 1_081)
        )
        let existing = Set((draft.days[.monday] ?? []).map(\.startMinute))

        draft = HiveScheduleEditingReducer.reduce(draft, event: .addSlot(day: .monday))

        let added = (draft.days[.monday] ?? []).map(\.startMinute).filter { !existing.contains($0) }
        #expect(added == [1_170])
    }

    @Test("Hot-water edits change ON/OFF values without affecting heating drafts")
    func hotWaterEditingIsKindSpecific() throws {
        let original = makeHiveScheduleTestFixture(kind: .hotWater)
        var draft = HiveScheduleEditorDraft(schedule: original)
        let slotID = try #require(draft.days[.monday]?.first?.id)

        draft = HiveScheduleEditingReducer.reduce(
            draft,
            event: .updateHotWaterValue(day: .monday, slotID: slotID, isOn: false)
        )
        #expect(draft.days[.monday]?.first?.value == .hotWater(isOn: false))

        let unchanged = HiveScheduleEditingReducer.reduce(
            draft,
            event: .updateHeatingTarget(day: .monday, slotID: slotID, targetCelsius: 21)
        )
        #expect(unchanged == draft)
    }

    @Test("Editing Dates round-trip minutes in the Hive account time zone rather than iPad-local time")
    func editingDateUsesScheduleTimeZone() {
        let date = HiveScheduleEditingReducer.defaultDate(forMinute: 360, timeZoneIdentifier: "Europe/London")
        #expect(HiveScheduleEditingReducer.minute(from: date, timeZoneIdentifier: "Europe/London") == 360)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        let components = calendar.dateComponents([.hour, .minute], from: date)
        #expect(components.hour == 6)
        #expect(components.minute == 0)
    }

    @Test("Backend validation stays authoritative for impossible values")
    func impossibleTemperatureStillFailsBackendValidation() throws {
        let original = makeHiveScheduleTestFixture()
        var draft = HiveScheduleEditorDraft(schedule: original)
        let slotID = try #require(draft.days[.monday]?.first?.id)
        if let index = draft.days[.monday]?.firstIndex(where: { $0.id == slotID }) {
            draft.days[.monday]?[index].value = .heating(targetCelsius: .nan)
        }

        #expect(HiveScheduleEditingReducer.validationIssues(for: draft).contains(.invalidTargetTemperature(day: .monday, minute: 360)))
        #expect(HiveScheduleEditingReducer.validatedSchedule(for: draft) == nil)
    }
}
