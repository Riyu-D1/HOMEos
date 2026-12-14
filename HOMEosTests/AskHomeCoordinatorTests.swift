import Testing
import Foundation
import HomeCore
@testable import HOMEos

/// Hosted coordinator tests using fake operations only. No live AI provider,
/// network endpoint, adapter or credential store is contacted.
@MainActor
struct AskHomeCoordinatorTests {

    private let now = Date(timeIntervalSince1970: 1_749_988_800)

    private final class FakeAskHomeBackend: @unchecked Sendable {
        private let stateQueue = DispatchQueue(label: "AskHomeCoordinatorTests.FakeBackend")
        private var recordedProposePrompts: [String] = []
        private var recordedApproveIDs: [UUID] = []
        private var recordedRejectIDs: [UUID] = []
        private var pendingCallCount = 0

        var proposeImplementation: @Sendable (String) async throws -> AICommandProposalOutcome = { _ in
            .executed(summary: "No device changes are needed", results: [])
        }
        var approveImplementation: @Sendable (UUID) async throws -> [CommandResult] = { _ in [] }
        var rejectImplementation: @Sendable (UUID) async throws -> Void = { _ in }
        var pendingImplementation: @Sendable () async throws -> [AIPendingConfirmation] = { [] }

        var proposePrompts: [String] {
            stateQueue.sync { recordedProposePrompts }
        }

        var approveIDs: [UUID] {
            stateQueue.sync { recordedApproveIDs }
        }

        var rejectIDs: [UUID] {
            stateQueue.sync { recordedRejectIDs }
        }

        var pendingCalls: Int {
            stateQueue.sync { pendingCallCount }
        }

        func operations() -> AskHomeOperations {
            AskHomeOperations(
                propose: { prompt in
                    self.stateQueue.sync {
                        self.recordedProposePrompts.append(prompt)
                    }
                    return try await self.proposeImplementation(prompt)
                },
                approve: { id in
                    self.stateQueue.sync {
                        self.recordedApproveIDs.append(id)
                    }
                    return try await self.approveImplementation(id)
                },
                reject: { id in
                    self.stateQueue.sync {
                        self.recordedRejectIDs.append(id)
                    }
                    return try await self.rejectImplementation(id)
                },
                pendingConfirmations: {
                    self.stateQueue.sync {
                        self.pendingCallCount += 1
                    }
                    return try await self.pendingImplementation()
                }
            )
        }
    }

    private func action(
        device: String = "Kitchen Lamp",
        room: String? = "Kitchen",
        command: DeviceCommand = .setPower(false),
        id: String = "lamp"
    ) -> AIAction {
        AIAction(
            deviceID: DeviceID(rawValue: "test.\(id)"),
            deviceName: device,
            roomName: room,
            command: command
        )
    }

    private func confirmation(
        commands: [AIAction]? = nil,
        expiresAt: Date? = nil,
        id: String = "00000000-0000-0000-0000-000000000001",
        summary: String = "Turn off Kitchen Lamp"
    ) -> AIPendingConfirmation {
        AIPendingConfirmation(
            id: UUID(uuidString: id)!,
            createdAt: now,
            expiresAt: expiresAt ?? now.addingTimeInterval(300),
            summary: summary,
            commands: commands ?? [action()],
            status: .pending
        )
    }

    private func coordinator(fake: FakeAskHomeBackend) -> AskHomeCoordinator {
        let fixedNow = now
        return AskHomeCoordinator(
            operations: fake.operations(),
            dateProvider: { fixedNow }
        )
    }

    private func completedResult(for action: AIAction, status: CommandResultStatus = .completed) -> CommandResult {
        CommandResult(
            deviceID: action.deviceID,
            command: action.command,
            status: status,
            completedAt: now
        )
    }

    // MARK: Validation and duplicate prevention

    @Test func emptyPromptProducesLocalValidationAndDoesNotCallBackend() {
        let fake = FakeAskHomeBackend()
        let coordinator = coordinator(fake: fake)
        coordinator.prompt = " \n\t "

        let task = coordinator.submitPrompt()

        #expect(task == nil)
        #expect(fake.proposePrompts.isEmpty)
        guard case .failed(let failure) = coordinator.phase else {
            Issue.record("Expected local validation failure")
            return
        }
        #expect(failure.kind == .emptyPrompt)
        #expect(failure.title == "Type a command first")
    }

    @Test func inProgressProposalPreventsDuplicateBackendCalls() async {
        let fake = FakeAskHomeBackend()
        fake.proposeImplementation = { _ in
            try? await Task.sleep(nanoseconds: 100_000_000)
            return .executed(summary: "No device changes are needed", results: [])
        }
        let coordinator = coordinator(fake: fake)
        coordinator.prompt = "turn off the office plug"

        let first = coordinator.submitPrompt()
        let duplicate = coordinator.submitPrompt()
        #expect(first != nil)
        #expect(duplicate == nil)
        await first?.value

        #expect(fake.proposePrompts == ["turn off the office plug"])
        guard case .completed = coordinator.phase else {
            Issue.record("Expected completion after first proposal")
            return
        }
    }

    @Test func visibleConfirmationPreventsAnotherProposalUntilDecision() async {
        let pending = confirmation()
        let fake = FakeAskHomeBackend()
        fake.proposeImplementation = { _ in .confirmationRequired(pending) }
        let coordinator = coordinator(fake: fake)
        coordinator.prompt = "turn off the office plug"

        await coordinator.submitPrompt()?.value
        #expect(fake.proposePrompts.count == 1)
        #expect(coordinator.canSubmit == false)

        let duplicate = coordinator.submitPrompt()
        #expect(duplicate == nil)
        #expect(fake.proposePrompts.count == 1)
    }

    // MARK: Proposal outcomes

    @Test func immediateExecutionOutcomeUsesFakeOperationAndCompletesHonestly() async {
        let lampAction = action()
        let result = completedResult(for: lampAction)
        let fake = FakeAskHomeBackend()
        fake.proposeImplementation = { _ in
            .executed(summary: "Turn off Kitchen Lamp", results: [result])
        }
        let coordinator = coordinator(fake: fake)
        coordinator.prompt = "  turn off the office plug  "

        await coordinator.submitPrompt()?.value

        #expect(fake.proposePrompts == ["turn off the office plug"])
        guard case .completed(let completion) = coordinator.phase else {
            Issue.record("Expected completed immediate outcome")
            return
        }
        #expect(completion.kind == .executed)
        #expect(completion.title == "Command completed")
        #expect(completion.summary == "Turn off Kitchen Lamp")
        #expect(completion.results.count == 1)
        #expect(completion.results[0].commandSummary == "Turn off")
    }

    @Test func confirmationRequiredOutcomePublishesExactReviewState() async {
        let thermostat = action(
            device: "Hall Thermostat",
            room: "Hallway",
            command: .setThermostatSetpoint(celsius: 21.5),
            id: "thermostat"
        )
        let lamp = action(command: .setPower(false))
        let pending = confirmation(commands: [thermostat, lamp], summary: "Set heating and turn off lamp")
        let fake = FakeAskHomeBackend()
        fake.proposeImplementation = { _ in .confirmationRequired(pending) }
        let coordinator = coordinator(fake: fake)
        coordinator.prompt = "set heat and turn off lamp"

        await coordinator.submitPrompt()?.value

        guard case .confirmationRequired(let state) = coordinator.phase else {
            Issue.record("Expected confirmation-required state")
            return
        }
        #expect(state.confirmation == pending)
        #expect(state.presentation.isBulk)
        #expect(state.presentation.includesSensitiveActions)
        #expect(state.presentation.actions.map(\.exactSummary) == [
            "Set heating to 21.5°C — Hall Thermostat, Hallway",
            "Turn off — Kitchen Lamp, Kitchen"
        ])
        #expect(coordinator.pendingConfirmationCount == 1)
    }

    // MARK: Approve/reject/expiry/failure

    @Test func approveExecutesStoredConfirmationOnceAndReportsResults() async {
        let lampAction = action()
        let pending = confirmation(commands: [lampAction])
        let result = completedResult(for: lampAction)
        let fake = FakeAskHomeBackend()
        fake.proposeImplementation = { _ in .confirmationRequired(pending) }
        fake.approveImplementation = { _ in
            try? await Task.sleep(nanoseconds: 50_000_000)
            return [result]
        }
        let coordinator = coordinator(fake: fake)
        coordinator.prompt = "turn off lamp"
        await coordinator.submitPrompt()?.value

        let approval = coordinator.approveCurrentConfirmation()
        let duplicate = coordinator.approveCurrentConfirmation()
        #expect(approval != nil)
        #expect(duplicate == nil)
        await approval?.value

        #expect(fake.approveIDs == [pending.id])
        #expect(fake.rejectIDs.isEmpty)
        #expect(coordinator.pendingConfirmationCount == 0)
        guard case .completed(let completion) = coordinator.phase else {
            Issue.record("Expected approval completion")
            return
        }
        #expect(completion.kind == .approved)
        #expect(completion.title == "Approved action completed")
        #expect(completion.results[0].targetName == "Kitchen Lamp")
        #expect(completion.detail == "Only the proposed actions were run.")
    }

    @Test func rejectUsesFakeOperationAndReportsNoCommandsRan() async {
        let pending = confirmation()
        let fake = FakeAskHomeBackend()
        fake.proposeImplementation = { _ in .confirmationRequired(pending) }
        let coordinator = coordinator(fake: fake)
        coordinator.prompt = "turn off lamp"
        await coordinator.submitPrompt()?.value

        let rejection = coordinator.rejectCurrentConfirmation()
        let duplicate = coordinator.rejectCurrentConfirmation()
        #expect(rejection != nil)
        #expect(duplicate == nil)
        await rejection?.value

        #expect(fake.rejectIDs == [pending.id])
        #expect(fake.approveIDs.isEmpty)
        #expect(coordinator.pendingConfirmationCount == 0)
        guard case .completed(let completion) = coordinator.phase else {
            Issue.record("Expected rejection completion")
            return
        }
        #expect(completion.kind == .rejected)
        #expect(completion.detail == "No commands were run.")
    }

    @Test func expiredApprovalMapsToExplicitExpiryWithoutImplyingExecution() async {
        let pending = confirmation(expiresAt: now.addingTimeInterval(-1))
        let fake = FakeAskHomeBackend()
        fake.proposeImplementation = { _ in .confirmationRequired(pending) }
        fake.approveImplementation = { _ in
            throw HomeCoreError.commandRejected("AI confirmation has expired")
        }
        let coordinator = coordinator(fake: fake)
        coordinator.prompt = "turn off lamp"
        await coordinator.submitPrompt()?.value

        await coordinator.approveCurrentConfirmation()?.value

        #expect(fake.approveIDs == [pending.id])
        guard case .failed(let failure) = coordinator.phase else {
            Issue.record("Expected expired failure")
            return
        }
        #expect(failure.kind == .expired)
        #expect(failure.title == "This proposal expired")
        #expect(failure.message.contains("Ask HOMEos again"))
        #expect(failure.message.contains("completed") == false)
    }

    @Test func approvalFailureWarnsAboutPossiblePartialExecutionAndDoesNotEchoSecrets() async {
        let pending = confirmation()
        let secret = "https://provider.example/internal api_key=sk-testsecret123456 Bearer very-secret-token"
        let fake = FakeAskHomeBackend()
        fake.proposeImplementation = { _ in .confirmationRequired(pending) }
        fake.approveImplementation = { _ in
            throw HomeCoreError.network(secret)
        }
        let coordinator = coordinator(fake: fake)
        coordinator.prompt = "turn off lamp"
        await coordinator.submitPrompt()?.value

        await coordinator.approveCurrentConfirmation()?.value

        guard case .failed(let failure) = coordinator.phase else {
            Issue.record("Expected approval failure")
            return
        }
        #expect(failure.kind == .approvalIncomplete)
        #expect(failure.action == .openActivity)
        #expect(failure.message.contains("may already have run"))
        #expect(failure.message.contains("provider.example") == false)
        #expect(failure.message.contains("sk-testsecret123456") == false)
        #expect(failure.message.contains("very-secret-token") == false)
    }

    @Test func proposalFailureUsesActionableCopyWithoutProviderEndpointOrSecret() async {
        let secret = "https://provider.example/internal api_key=sk-testsecret123456"
        let fake = FakeAskHomeBackend()
        fake.proposeImplementation = { _ in
            throw AIProviderError.httpStatus(500, secret)
        }
        let coordinator = coordinator(fake: fake)
        coordinator.prompt = "turn off lamp"

        await coordinator.submitPrompt()?.value

        guard case .failed(let failure) = coordinator.phase else {
            Issue.record("Expected proposal failure")
            return
        }
        #expect(failure.kind == .providerUnavailable)
        #expect(failure.message == "The AI provider couldn’t be reached. Check the connection, then try again.")
        #expect(failure.message.contains("provider.example") == false)
        #expect(failure.message.contains("sk-testsecret123456") == false)
    }

    @Test func readOnlySampleOperationsFailTruthfullyWithoutProviderOrExecution() async throws {
        let operations = AskHomeOperations.readOnlySample()

        do {
            _ = try await operations.propose("turn off the lamp")
            Issue.record("Expected the read-only sample proposal to fail")
        } catch {
            #expect(error is AskHomeReadOnlySampleError)
            let failure = AskHomeReducer.failure(for: error, context: .propose, now: now)
            #expect(failure.kind == .readOnlySample)
            #expect(failure.title == "Sample UI is read-only")
            #expect(failure.message.contains("No AI provider was contacted"))
            #expect(failure.message.contains("no device command was sent"))
        }

        do {
            _ = try await operations.approve(UUID())
            Issue.record("Expected the read-only sample approval to fail")
        } catch {
            #expect(error is AskHomeReadOnlySampleError)
        }
        #expect(try await operations.pendingConfirmations().isEmpty)
    }

    // MARK: Pending confirmation restoration

    @Test func restorePendingConfirmationsUsesFakeOperationAndChoosesNearestExpiry() async {
        let soon = confirmation(
            id: "00000000-0000-0000-0000-000000000002",
            summary: "Soon proposal"
        )
        let later = confirmation(
            expiresAt: now.addingTimeInterval(600),
            id: "00000000-0000-0000-0000-000000000003",
            summary: "Later proposal"
        )
        let fake = FakeAskHomeBackend()
        fake.pendingImplementation = { [later, soon] }
        let coordinator = coordinator(fake: fake)

        await coordinator.restorePendingConfirmations()?.value

        #expect(fake.pendingCalls == 1)
        #expect(coordinator.pendingConfirmationCount == 2)
        guard case .confirmationRequired(let state) = coordinator.phase else {
            Issue.record("Expected restored confirmation")
            return
        }
        #expect(state.confirmation.id == soon.id)
        #expect(state.presentation.queueText == "Proposal 1 of 2")
    }

    @Test func duplicatePendingRestoreDoesNotDuplicateOperationWhileInProgress() async {
        let fake = FakeAskHomeBackend()
        fake.pendingImplementation = {
            try? await Task.sleep(nanoseconds: 100_000_000)
            return []
        }
        let coordinator = coordinator(fake: fake)

        let first = coordinator.restorePendingConfirmations()
        let duplicate = coordinator.restorePendingConfirmations()
        #expect(first != nil)
        // The coordinator may return the same in-flight task rather than nil;
        // either way it must not start a duplicate operation.
        await first?.value
        await duplicate?.value

        #expect(fake.pendingCalls == 1)
    }

    @Test func failedPendingRestoreIsExplicitAndRetryable() async {
        let fake = FakeAskHomeBackend()
        fake.pendingImplementation = {
            throw HomeCoreError.persistence("database unavailable")
        }
        let coordinator = coordinator(fake: fake)

        await coordinator.restorePendingConfirmations()?.value

        guard case .failed(let failure) = coordinator.phase else {
            Issue.record("Expected pending restore failure")
            return
        }
        #expect(failure.kind == .pendingRestoreFailed)
        #expect(failure.action == .retryPendingRestore)
        #expect(failure.message == "Try again.")
    }
}
