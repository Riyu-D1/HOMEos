import Foundation
import HomeCore

/// Main-actor coordinator for the compact one-shot Ask HOMEos command bar.
///
/// The coordinator owns UI-local loading state only. It does not construct an
/// AI provider, retain conversational memory or execute output autonomously:
/// every backend call goes through the narrow injected `AskHomeOperations`
/// surface, and confirmation-required proposals remain visible for explicit
/// approve/reject decisions.
@MainActor
final class AskHomeCoordinator: ObservableObject {
    @Published var prompt: String
    @Published private(set) var phase: AskHomePhase

    private let operations: AskHomeOperations
    private let dateProvider: @Sendable () -> Date

    private var proposalTask: Task<Void, Never>?
    private var approvalTask: Task<Void, Never>?
    private var rejectionTask: Task<Void, Never>?
    private var restoreTask: Task<Void, Never>?
    private var pendingConfirmationQueue: [AIPendingConfirmation] = []

    init(
        operations: AskHomeOperations,
        initialPrompt: String = "",
        dateProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.operations = operations
        self.prompt = initialPrompt
        self.phase = .idle
        self.dateProvider = dateProvider
    }

    deinit {
        proposalTask?.cancel()
        approvalTask?.cancel()
        rejectionTask?.cancel()
        restoreTask?.cancel()
    }

    var canSubmit: Bool {
        AskHomeReducer.canSubmit(prompt: prompt, phase: phase)
    }

    var isBusy: Bool {
        phase.isBusy
    }

    var pendingConfirmationCount: Int {
        pendingConfirmationQueue.count
    }

    /// Starts a one-shot proposal. Returns the bounded task so tests can await
    /// it. Returns nil when validation fails or another proposal/confirmation
    /// is already in progress; duplicate taps therefore cannot duplicate work.
    @discardableResult
    func submitPrompt() -> Task<Void, Never>? {
        switch AskHomeReducer.validatePrompt(prompt) {
        case .empty:
            phase = .failed(AskHomeReducer.emptyPromptFailure())
            return nil
        case .valid(let trimmedPrompt):
            guard phase.allowsNewProposal else { return nil }
            phase = AskHomeReducer.proposingPhase(prompt: trimmedPrompt)

            let task = Task { [weak self] in
                guard let self else { return }
                do {
                    let outcome = try await self.operations.propose(trimmedPrompt)
                    guard !Task.isCancelled else { return }
                    self.handleProposalOutcome(outcome)
                } catch {
                    guard !Task.isCancelled else { return }
                    self.phase = .failed(AskHomeReducer.failure(
                        for: error,
                        context: .propose,
                        now: self.dateProvider()
                    ))
                }
            }
            proposalTask = task
            return task
        }
    }

    /// Restores durable pending confirmations without contacting a provider.
    /// The operation is ignored while proposal/approval work is visibly in
    /// progress so restored state cannot clobber the exact action list a user
    /// is currently reviewing.
    @discardableResult
    func restorePendingConfirmations() -> Task<Void, Never>? {
        if let restoreTask {
            return restoreTask
        }
        guard phase.allowsNewProposal else { return nil }

        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                self.restoreTask = nil
            }
            do {
                let confirmations = try await self.operations.pendingConfirmations()
                guard !Task.isCancelled else { return }
                let now = self.dateProvider()
                let ordered = AskHomeReducer.orderedPendingConfirmations(confirmations, now: now)
                self.pendingConfirmationQueue = ordered

                if let first = ordered.first {
                    self.phase = .confirmationRequired(AskHomeReducer.confirmationState(
                        first,
                        now: now,
                        queuePosition: 1,
                        queueCount: ordered.count
                    ))
                } else if case .failed(let failure) = self.phase, failure.kind == .pendingRestoreFailed {
                    self.phase = .idle
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.phase = .failed(AskHomeReducer.failure(
                    for: error,
                    context: .restorePending,
                    now: self.dateProvider()
                ))
            }
        }
        restoreTask = task
        return task
    }

    /// Approves the visible stored confirmation. Approval is explicit and the
    /// UI never presents the proposal as successful until execution results
    /// return. Duplicate calls are ignored once the phase changes to approving.
    @discardableResult
    func approveCurrentConfirmation() -> Task<Void, Never>? {
        guard case .confirmationRequired(let state) = phase else { return nil }
        phase = .approving(state)
        let confirmation = state.confirmation

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let results = try await self.operations.approve(confirmation.id)
                guard !Task.isCancelled else { return }
                self.removePendingConfirmation(id: confirmation.id)
                self.phase = .completed(AskHomeReducer.approvalCompletion(
                    confirmation: confirmation,
                    results: results,
                    remainingPendingConfirmationCount: self.pendingConfirmationQueue.count
                ))
            } catch {
                guard !Task.isCancelled else { return }
                self.phase = .failed(AskHomeReducer.failure(
                    for: error,
                    context: .approve,
                    now: self.dateProvider(),
                    confirmation: confirmation
                ))
            }
        }
        approvalTask = task
        return task
    }

    /// Rejects the visible stored confirmation. Rejection is explicit and no
    /// commands are run by that decision.
    @discardableResult
    func rejectCurrentConfirmation() -> Task<Void, Never>? {
        guard case .confirmationRequired(let state) = phase else { return nil }
        phase = .rejecting(state)
        let confirmation = state.confirmation

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.operations.reject(confirmation.id)
                guard !Task.isCancelled else { return }
                self.removePendingConfirmation(id: confirmation.id)
                self.phase = .completed(AskHomeReducer.rejectionCompletion(
                    confirmation: confirmation,
                    remainingPendingConfirmationCount: self.pendingConfirmationQueue.count
                ))
            } catch {
                guard !Task.isCancelled else { return }
                self.phase = .failed(AskHomeReducer.failure(
                    for: error,
                    context: .reject,
                    now: self.dateProvider(),
                    confirmation: confirmation
                ))
            }
        }
        rejectionTask = task
        return task
    }

    /// Refreshes pending confirmations after a completed decision when the
    /// user explicitly asks to review the next one.
    @discardableResult
    func reviewNextPendingConfirmation() -> Task<Void, Never>? {
        restorePendingConfirmations()
    }

    /// Dismisses a terminal completion/failure panel. This is not conversational
    /// memory: the prompt remains editable locally, but no prior model turns or
    /// hidden execution state are retained by the component.
    func dismissOutcome() {
        switch phase {
        case .completed, .failed:
            phase = .idle
        case .idle, .proposing, .confirmationRequired, .approving, .rejecting:
            break
        }
    }

    private func handleProposalOutcome(_ outcome: AICommandProposalOutcome) {
        let now = dateProvider()
        // Drop locally expired/non-pending entries before deriving either a
        // confirmation queue position or an immediate completion's remaining
        // pending count. Backend APIs lazily persist expiry; this local filter
        // only affects presentation ordering/counts.
        pendingConfirmationQueue = AskHomeReducer.orderedPendingConfirmations(pendingConfirmationQueue, now: now)
        if case .confirmationRequired(let confirmation) = outcome {
            // A fresh sensitive proposal does not invalidate older durable
            // pending confirmations. Preserve the known queue and order the
            // merged set deterministically.
            let merged = pendingConfirmationQueue.filter { $0.id != confirmation.id } + [confirmation]
            pendingConfirmationQueue = AskHomeReducer.orderedPendingConfirmations(merged, now: now)
        }
        let position = positionInPendingQueue(for: outcome) ?? 1
        phase = AskHomeReducer.phase(
            for: outcome,
            now: now,
            queuePosition: position,
            queueCount: pendingConfirmationQueue.count,
            remainingPendingConfirmationCount: pendingConfirmationQueue.count
        )
    }

    private func positionInPendingQueue(for outcome: AICommandProposalOutcome) -> Int? {
        guard case .confirmationRequired(let confirmation) = outcome else { return nil }
        return pendingConfirmationQueue.firstIndex(where: { $0.id == confirmation.id }).map { $0 + 1 }
    }

    private func removePendingConfirmation(id: UUID) {
        pendingConfirmationQueue.removeAll { $0.id == id }
    }
}
