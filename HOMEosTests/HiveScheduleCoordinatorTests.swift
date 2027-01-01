import Foundation
import HomeCore
import Testing
@testable import HOMEos

@MainActor
struct HiveScheduleCoordinatorTests {
    private func makeEditor(
        backend: FakeHiveScheduleBackend,
        readOnly: Bool = false,
        kind: HiveScheduleKind = .heating,
        stateProvenanceCopy: String = "Hive cloud state is poll-derived, not realtime."
    ) -> HiveScheduleEditorCoordinator {
        let device = makeHiveScheduleTestDevice(kind: kind)
        let entry = HiveScheduleEntry(
            kind: kind,
            minimumHeatingCelsius: kind == .heating ? 5 : nil,
            maximumHeatingCelsius: kind == .heating ? 32 : nil
        )
        return HiveScheduleEditorCoordinator(
            backend: backend,
            device: device,
            entry: entry,
            readOnly: readOnly,
            readOnlyNotice: readOnly ? "Fixture is read-only" : nil,
            dateProvider: { Date(timeIntervalSince1970: 1_748_851_200) },
            locale: Locale(identifier: "en_GB"),
            stateProvenanceCopy: stateProvenanceCopy
        )
    }

    @Test("Loading installs the exact confirmed week separately from the editable draft")
    func loadSuccess() async throws {
        let schedule = makeHiveScheduleTestFixture(targetCelsius: 20)
        let backend = FakeHiveScheduleBackend(schedules: [.heating: schedule])
        let editor = makeEditor(backend: backend)

        await editor.load()

        #expect(editor.state.loadState == .loaded)
        #expect(editor.state.originalSchedule == schedule)
        #expect(editor.state.originalPresentation?.days.count == 7)
        #expect(editor.state.draft != nil)
        #expect(editor.state.validationIssues.isEmpty)
        #expect(editor.state.editorMode == .viewing)
        let operations = await backend.operations
        #expect(operations.count == 1)
    }

    @Test("Load-time refresh updates mode context and heating range instead of trusting stale detail state")
    func refreshedDeviceContextIsUsed() async {
        let backend = FakeHiveScheduleBackend(schedules: [.heating: makeHiveScheduleTestFixture()])
        let refreshed = makeDeviceDetailFixture(
            name: "Hall thermostat",
            capabilities: [.thermostat(ThermostatCapability(minimumCelsius: 7, maximumCelsius: 25))],
            values: [.thermostatMode: .string(ThermostatMode.manual.rawValue)],
            integrationID: "hive.main"
        )
        await backend.setRefreshedDevice(refreshed)
        let editor = makeEditor(backend: backend)

        await editor.load()

        #expect(editor.state.modeContext == .scheduleModeInactive(modeTitle: "Manual"))
        #expect(editor.state.draft?.minimumHeatingCelsius == 7)
        #expect(editor.state.draft?.maximumHeatingCelsius == 25)
    }

    @Test("A refreshed device missing its matching capability fails closed rather than inventing a heating range")
    func missingRefreshedCapabilityFailsClosed() async {
        let backend = FakeHiveScheduleBackend(schedules: [.heating: makeHiveScheduleTestFixture()])
        let refreshed = makeDeviceDetailFixture(
            name: "Hall thermostat",
            capabilities: [],
            values: [:],
            integrationID: "hive.main"
        )
        await backend.setRefreshedDevice(refreshed)
        let editor = makeEditor(backend: backend)

        await editor.load()

        guard case .failed(let failure) = editor.state.loadState else {
            Issue.record("Expected missing refreshed capability to fail closed")
            return
        }
        #expect(failure.kind == .malformed)
        #expect(failure.message.contains("won’t infer"))
        #expect(editor.state.originalSchedule == nil)
        #expect(editor.state.draft == nil)
    }

    @Test("Malformed upstream weeks remain failures rather than becoming invented editable data")
    func malformedLoadFailure() async {
        let backend = FakeHiveScheduleBackend(schedules: [.heating: makeHiveScheduleTestFixture()])
        await backend.setLoadError(HiveScheduleValidationError.emptyDay(.monday))
        let editor = makeEditor(backend: backend)

        await editor.load()

        guard case .failed(let failure) = editor.state.loadState else {
            Issue.record("Expected a load failure")
            return
        }
        #expect(failure.kind == .malformed)
        #expect(failure.message.contains("incomplete or malformed"))
        #expect(editor.state.originalSchedule == nil)
        #expect(editor.state.draft == nil)
    }

    @Test("Unsupported schedules use truthful non-destructive copy")
    func unsupportedLoadFailure() async {
        let backend = FakeHiveScheduleBackend(schedules: [:])
        let editor = makeEditor(backend: backend)

        await editor.load()

        guard case .failed(let failure) = editor.state.loadState else {
            Issue.record("Expected a load failure")
            return
        }
        #expect(failure.kind == .unsupported)
        #expect(failure.message.contains("won’t invent"))
        #expect(failure.message.contains("refresh Hive from Integrations"))
        #expect(!failure.canRetry)
    }

    @Test("A wrong-kind response is malformed backend data rather than editable truth")
    func wrongKindLoadFailure() async {
        let wrongKind = makeHiveScheduleTestFixture(kind: .hotWater)
        let backend = FakeHiveScheduleBackend(schedules: [.heating: makeHiveScheduleTestFixture()])
        await backend.setLoadScheduleOverride(wrongKind)
        let editor = makeEditor(backend: backend, kind: .heating)

        await editor.load()

        guard case .failed(let failure) = editor.state.loadState else {
            Issue.record("Expected a wrong-kind load failure")
            return
        }
        #expect(failure.kind == .malformed)
        #expect(editor.state.originalSchedule == nil)
        #expect(editor.state.draft == nil)
    }

    @Test("A stale slower reload cannot overwrite a newer loaded week")
    func staleLoadCompletionIsDiscarded() async throws {
        let older = makeHiveScheduleTestFixture(targetCelsius: 20)
        let newer = makeHiveScheduleTestFixture(targetCelsius: 21)
        let backend = FakeHiveScheduleBackend(schedules: [.heating: older])
        let editor = makeEditor(backend: backend)

        await backend.prepareToBlockNextLoad()
        async let staleLoad: Void = editor.load()
        var didBlock = false
        for _ in 0..<100 {
            if await backend.isLoadBlocked() {
                didBlock = true
                break
            }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        #expect(didBlock)

        await backend.setStoredSchedule(newer)
        await editor.load()
        await backend.releaseBlockedLoad()
        await staleLoad

        #expect(editor.state.originalSchedule == newer)
        let operations = await backend.operations
        let loadOperations = operations.filter {
            if case .load = $0 { return true }
            return false
        }
        #expect(loadOperations.count == 2)
    }

    @Test("A reviewed replacement writes only after the exact confirmation ID")
    func reviewConfirmWritesExactWeek() async throws {
        let original = makeHiveScheduleTestFixture(targetCelsius: 20)
        let backend = FakeHiveScheduleBackend(schedules: [.heating: original])
        let editor = makeEditor(backend: backend)
        await editor.load()
        editor.startEditing()
        let slotID = try #require(editor.state.draft?.days[.monday]?.first?.id)
        editor.updateHeatingTarget(day: .monday, slotID: slotID, delta: 0.5)

        #expect(editor.state.isDirty)
        #expect(editor.reviewReplacement())
        #expect(editor.state.editorMode == .reviewing)
        let confirmation = try #require(editor.requestReplacementConfirmation())
        #expect(confirmation.message.contains("Hall thermostat"))
        #expect(confirmation.message.contains("entire seven-day"))

        await editor.confirmReplacement(id: confirmation.id)

        guard case .succeeded = editor.state.saveState else {
            Issue.record("Expected a confirmed save success")
            return
        }
        let replacements = await backend.replacements
        #expect(replacements.count == 1)
        let replacement = try #require(replacements.first?.schedule)
        guard case .heating(let target)? = replacement.days[.monday]?.first?.value else {
            Issue.record("Expected first Monday replacement slot to be heating")
            return
        }
        #expect(target == 20.5)
        #expect(editor.state.originalSchedule == replacement)
        #expect(editor.state.editorMode == .viewing)
        #expect(!editor.state.isDirty)

        // Confirmation models are single-use even if a caller accidentally
        // replays the exact ID after success.
        await editor.confirmReplacement(id: confirmation.id)
        let replacementsAfterReplay = await backend.replacements
        #expect(replacementsAfterReplay.count == 1)
    }

    @Test("Successful replacement refreshes mode and range context from post-write verification")
    func successfulReplacementUsesPostWriteDeviceContext() async throws {
        let original = makeHiveScheduleTestFixture(targetCelsius: 20)
        let backend = FakeHiveScheduleBackend(schedules: [.heating: original])
        let editor = makeEditor(backend: backend)
        await editor.load()
        #expect(editor.state.modeContext == .scheduleModeActive(modeTitle: "Schedule"))

        let postWriteDevice = makeDeviceDetailFixture(
            name: "Refreshed hall thermostat",
            capabilities: [.thermostat(ThermostatCapability(minimumCelsius: 7, maximumCelsius: 25))],
            values: [.thermostatMode: .string(ThermostatMode.manual.rawValue)],
            integrationID: "hive.main"
        )
        await backend.setRefreshedDevice(postWriteDevice)
        editor.startEditing()
        let slotID = try #require(editor.state.draft?.days[.monday]?.first?.id)
        editor.updateHeatingTarget(day: .monday, slotID: slotID, delta: 0.5)
        #expect(editor.reviewReplacement())
        let confirmation = try #require(editor.requestReplacementConfirmation())

        await editor.confirmReplacement(id: confirmation.id)

        guard case .succeeded = editor.state.saveState else {
            Issue.record("Expected replacement success before checking post-write context")
            return
        }
        #expect(editor.state.deviceName == "Refreshed hall thermostat")
        #expect(editor.state.modeContext == .scheduleModeInactive(modeTitle: "Manual"))
        #expect(editor.state.draft?.minimumHeatingCelsius == 7)
        #expect(editor.state.draft?.maximumHeatingCelsius == 25)
    }

    @Test("Hot-water replacements use the independent whole-week value path")
    func hotWaterReviewConfirmWritesExactWeek() async throws {
        let original = makeHiveScheduleTestFixture(kind: .hotWater)
        let backend = FakeHiveScheduleBackend(schedules: [.hotWater: original])
        let editor = makeEditor(backend: backend, kind: .hotWater)
        await editor.load()
        editor.startEditing()
        let slotID = try #require(editor.state.draft?.days[.monday]?.first?.id)
        editor.updateHotWaterValue(day: .monday, slotID: slotID, isOn: false)

        #expect(editor.reviewReplacement())
        let confirmation = try #require(editor.requestReplacementConfirmation())
        #expect(confirmation.title == "Replace hot-water schedule?")
        await editor.confirmReplacement(id: confirmation.id)

        let replacements = await backend.replacements
        #expect(replacements.count == 1)
        #expect(replacements.first?.schedule.kind == .hotWater)
        #expect(replacements.first?.schedule.days[.monday]?.first?.value == .hotWater(isOn: false))
        guard case .succeeded = editor.state.saveState else {
            Issue.record("Expected hot-water save success")
            return
        }
    }

    @Test("Cancelling confirmation performs no backend write and a stale ID remains inert")
    func cancelledAndStaleConfirmationDoesNotWrite() async throws {
        let original = makeHiveScheduleTestFixture()
        let backend = FakeHiveScheduleBackend(schedules: [.heating: original])
        let editor = makeEditor(backend: backend)
        await editor.load()
        editor.startEditing()
        let slotID = try #require(editor.state.draft?.days[.monday]?.first?.id)
        editor.updateHeatingTarget(day: .monday, slotID: slotID, delta: 1)
        #expect(editor.reviewReplacement())
        let confirmation = try #require(editor.requestReplacementConfirmation())

        editor.cancelReplacementConfirmation(id: confirmation.id)
        await editor.confirmReplacement(id: confirmation.id)

        let replacements = await backend.replacements
        #expect(replacements.isEmpty)
        #expect(editor.state.editorMode == .reviewing)
        #expect(editor.state.saveState == .idle)
    }

    @Test("Verification failure never converts the proposed replacement into confirmed truth")
    func verificationFailureKeepsOriginalVisible() async throws {
        let original = makeHiveScheduleTestFixture(targetCelsius: 20)
        let backend = FakeHiveScheduleBackend(schedules: [.heating: original])
        await backend.setReplaceError(HiveScheduleVerificationTestError())
        let editor = makeEditor(backend: backend)
        await editor.load()
        editor.startEditing()
        let slotID = try #require(editor.state.draft?.days[.monday]?.first?.id)
        editor.updateHeatingTarget(day: .monday, slotID: slotID, delta: 1)
        #expect(editor.reviewReplacement())
        let confirmation = try #require(editor.requestReplacementConfirmation())

        await editor.confirmReplacement(id: confirmation.id)

        guard case .failed(let failure) = editor.state.saveState else {
            Issue.record("Expected a save failure")
            return
        }
        #expect(failure.kind == .verificationFailed)
        #expect(failure.message.contains("last confirmed schedule remains visible"))
        #expect(editor.state.originalSchedule == original)
        #expect(editor.state.editorMode == .reviewing)
        #expect(editor.state.reviewPresentation != nil)
        #expect(editor.state.isDirty)
        let replacements = await backend.replacements
        #expect(replacements.isEmpty)
        let stored = await backend.storedSchedule(kind: .heating)
        #expect(stored == original)
    }

    @Test("Invalid or unchanged drafts cannot enter destructive review")
    func invalidOrUnchangedDraftDoesNotReview() async throws {
        let backend = FakeHiveScheduleBackend(schedules: [.heating: makeHiveScheduleTestFixture()])
        let editor = makeEditor(backend: backend)
        await editor.load()
        editor.startEditing()

        #expect(!editor.reviewReplacement())
        #expect(editor.state.editorMode == .editing)
        #expect(editor.state.reviewPresentation == nil)

        let slots = try #require(editor.state.draft?.days[.tuesday])
        for slot in slots {
            editor.removeSlot(day: .tuesday, slotID: slot.id)
        }
        #expect(!editor.state.validationIssues.isEmpty)
        #expect(!editor.reviewReplacement())
        #expect(editor.state.editorMode == .editing)
    }

    @Test("Discarding draft changes restores the exact confirmed week and leaves destructive review")
    func discardDraftRestoresConfirmedWeek() async throws {
        let original = makeHiveScheduleTestFixture(targetCelsius: 20)
        let backend = FakeHiveScheduleBackend(schedules: [.heating: original])
        let editor = makeEditor(backend: backend)
        await editor.load()
        editor.startEditing()
        let slotID = try #require(editor.state.draft?.days[.monday]?.first?.id)
        editor.updateHeatingTarget(day: .monday, slotID: slotID, delta: 1)
        editor.addSlot(day: .wednesday)
        #expect(editor.state.isDirty)

        editor.discardDraftChanges()

        #expect(editor.state.editorMode == .viewing)
        #expect(!editor.state.isDirty)
        #expect(editor.state.reviewPresentation == nil)
        #expect(editor.state.replacementConfirmation == nil)
        let restored = try #require(editor.state.draft.flatMap { HiveScheduleEditingReducer.validatedSchedule(for: $0) })
        #expect(restored == original)
        let replacements = await backend.replacements
        #expect(replacements.isEmpty)
    }

    @Test("Retrying after write failure requires a fresh confirmation before any second write")
    func retryAfterFailureRequiresFreshConfirmation() async throws {
        let original = makeHiveScheduleTestFixture(targetCelsius: 20)
        let backend = FakeHiveScheduleBackend(schedules: [.heating: original])
        await backend.setReplaceError(HiveScheduleVerificationTestError())
        let editor = makeEditor(backend: backend)
        await editor.load()
        editor.startEditing()
        let slotID = try #require(editor.state.draft?.days[.monday]?.first?.id)
        editor.updateHeatingTarget(day: .monday, slotID: slotID, delta: 1)
        #expect(editor.reviewReplacement())
        let firstConfirmation = try #require(editor.requestReplacementConfirmation())
        await editor.confirmReplacement(id: firstConfirmation.id)
        guard case .failed = editor.state.saveState else {
            Issue.record("Expected the first write to fail in this test")
            return
        }

        // The failed confirmation does not silently become reusable.
        await editor.confirmReplacement(id: firstConfirmation.id)
        var operations = await backend.operations
        #expect(operations.filter {
            if case .replace = $0 { return true }
            return false
        }.count == 1)

        await backend.setReplaceError(nil)
        let retryConfirmation = try #require(editor.retryAfterSaveFailure())
        #expect(retryConfirmation.id != firstConfirmation.id)
        await editor.confirmReplacement(id: retryConfirmation.id)

        operations = await backend.operations
        #expect(operations.filter {
            if case .replace = $0 { return true }
            return false
        }.count == 2)
        guard case .succeeded = editor.state.saveState else {
            Issue.record("Expected the freshly confirmed retry to succeed")
            return
        }
    }

    @Test("Read-only sample mode never enters editing or reaches the replacement backend")
    func readOnlyModeBlocksWrites() async {
        let backend = FakeHiveScheduleBackend(schedules: [.heating: makeHiveScheduleTestFixture()])
        let editor = makeEditor(backend: backend, readOnly: true)
        await editor.load()

        editor.startEditing()

        #expect(editor.state.editorMode == .viewing)
        #expect(!editor.reviewReplacement())
        #expect(editor.requestReplacementConfirmation() == nil)
        let replacements = await backend.replacements
        #expect(replacements.isEmpty)
    }

    @Test("Sample provenance does not masquerade as live poll-derived Hive state")
    func sampleProvenanceCopyIsExplicit() async throws {
        let backend = FakeHiveScheduleBackend(schedules: [.heating: makeHiveScheduleTestFixture()])
        let editor = makeEditor(
            backend: backend,
            readOnly: true,
            stateProvenanceCopy: "Sample fixture data is not live Hive state and does not update continuously."
        )

        await editor.load()

        let generatedAtText = try #require(editor.state.originalPresentation?.progression?.generatedAtText)
        #expect(generatedAtText.contains("Sample fixture data is not live Hive state"))
        #expect(!generatedAtText.contains("Hive cloud state is poll-derived"))
    }

    @Test("Authentication and service copy is concise and actionable")
    func errorCopyClassification() {
        let auth = HiveScheduleErrorCopy.loadFailure(
            for: HomeCoreError.authenticationRequired("test"),
            scheduleKind: .hotWater
        )
        #expect(auth.kind == .authenticationRequired)
        #expect(auth.message.contains("Sign in to Hive"))

        let service = HiveScheduleErrorCopy.loadFailure(
            for: HomeCoreError.network("test"),
            scheduleKind: .heating
        )
        #expect(service.kind == .serviceUnavailable)
        #expect(service.message.contains("Check the connection"))

        let persistence = HiveScheduleErrorCopy.loadFailure(
            for: HomeCoreError.persistence("test"),
            scheduleKind: .heating
        )
        #expect(persistence.kind == .serviceUnavailable)
        #expect(!persistence.message.contains("incomplete or malformed"))

        let invalid = HiveScheduleErrorCopy.saveFailure(for: CommandValidationError.invalidValue("test"))
        #expect(invalid.kind == .validationRejected)
        #expect(invalid.message.contains("replacement was not sent"))
        #expect(invalid.writeOutcomeCopy.contains("was not sent"))

        let uncertain = HiveScheduleErrorCopy.saveFailure(for: HomeCoreError.commandRejected("test"))
        #expect(uncertain.kind == .serviceUnavailable)
        #expect(uncertain.message.contains("may or may not have applied"))
        #expect(uncertain.writeOutcomeCopy.contains("may or may not"))

        let verification = HiveScheduleErrorCopy.saveFailure(for: HiveScheduleVerificationTestError())
        #expect(verification.kind == .verificationFailed)
        #expect(verification.writeOutcomeCopy.contains("did not store the exact reviewed replacement"))
    }

    @Test("A week changed in Hive since editing began is rejected without overwriting it")
    func conflictRejectsReplacementAndKeepsNewerWeek() async throws {
        let original = makeHiveScheduleTestFixture(targetCelsius: 20)
        var newerDays = original.days
        for day in HiveScheduleDay.allCases {
            newerDays[day] = newerDays[day]?.map { slot in
                HiveScheduleSlot(startMinute: slot.startMinute, value: .heating(targetCelsius: 22.0))
            }
        }
        let newer = try HiveWeeklySchedule(kind: .heating, timeZoneIdentifier: "Europe/London", days: newerDays)

        let backend = FakeHiveScheduleBackend(schedules: [.heating: original])
        let editor = makeEditor(backend: backend)
        await editor.load()
        editor.startEditing()
        let slotID = try #require(editor.state.draft?.days[.monday]?.first?.id)
        editor.updateHeatingTarget(day: .monday, slotID: slotID, delta: 0.5)
        #expect(editor.reviewReplacement())

        // Someone else (the Hive app) saves a different week while the editor
        // is open, so the week the edit began from is no longer what Hive holds.
        await backend.setStoredSchedule(newer)

        let confirmation = try #require(editor.requestReplacementConfirmation())
        await editor.confirmReplacement(id: confirmation.id)

        guard case .failed(let failure) = editor.state.saveState else {
            Issue.record("Expected a conflict failure")
            return
        }
        #expect(failure.kind == .conflict)
        #expect(failure.title == "Schedule changed in Hive")
        #expect(editor.state.editorMode == .reviewing)
        // Nothing was written and the newer Hive week is untouched.
        let replacements = await backend.replacements
        #expect(replacements.isEmpty)
        let stored = await backend.storedSchedule(kind: .heating)
        #expect(stored == newer)
        // The last confirmed week shown beside the review is still the week
        // that was loaded, not the newer remote week.
        #expect(editor.state.originalSchedule == original)
    }
}
