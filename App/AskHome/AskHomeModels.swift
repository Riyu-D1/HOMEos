import Foundation
import HomeCore

/// Deterministic sample-mode error. It is deliberately distinct from transport
/// and backend failures so the reducer can explain that nothing was attempted.
struct AskHomeReadOnlySampleError: Error, Equatable, Sendable {}

/// Narrow app-side operation surface for the one-shot Ask HOMEos backend.
/// Live shell operations construct the configured service lazily per operation;
/// tests and deterministic sample mode inject truthful fakes. The component
/// itself never constructs a provider or owns credential access.
struct AskHomeOperations: Sendable {
    var propose: @Sendable (String) async throws -> AICommandProposalOutcome
    var approve: @Sendable (UUID) async throws -> [CommandResult]
    var reject: @Sendable (UUID) async throws -> Void
    var pendingConfirmations: @Sendable () async throws -> [AIPendingConfirmation]

    /// Thin adapter used after the configured `AIAssistantService` has been
    /// constructed. This initializer itself performs no provider, network or
    /// credential access.
    init(service: AIAssistantService) {
        self.init(
            propose: { prompt in
                try await service.propose(prompt: prompt)
            },
            approve: { id in
                try await service.approve(id: id)
            },
            reject: { id in
                try await service.reject(id: id)
            },
            pendingConfirmations: {
                try await service.pendingConfirmations()
            }
        )
    }

    init(
        propose: @escaping @Sendable (String) async throws -> AICommandProposalOutcome,
        approve: @escaping @Sendable (UUID) async throws -> [CommandResult],
        reject: @escaping @Sendable (UUID) async throws -> Void,
        pendingConfirmations: @escaping @Sendable () async throws -> [AIPendingConfirmation]
    ) {
        self.propose = propose
        self.approve = approve
        self.reject = reject
        self.pendingConfirmations = pendingConfirmations
    }

    /// Live shell operations. HomeController is asked to build the configured
    /// provider service inside each operation, so changing provider/key settings
    /// does not leave a stale provider object behind the command bar. The app
    /// injects HomeStore's externally approved executor here; execution must not
    /// bypass validation, duplicate prevention, pending state or error mapping.
    static func live(
        controller: HomeController,
        commandExecutor: @escaping AICommandExecutor
    ) -> AskHomeOperations {
        AskHomeOperations(
            propose: { prompt in
                let service = try await controller.makeConfiguredAIAssistantService(commandExecutor: commandExecutor)
                return try await AskHomeOperations(service: service).propose(prompt)
            },
            approve: { id in
                let service = try await controller.makeConfiguredAIAssistantService(commandExecutor: commandExecutor)
                return try await AskHomeOperations(service: service).approve(id)
            },
            reject: { id in
                let service = try await controller.makeConfiguredAIAssistantService(commandExecutor: commandExecutor)
                try await AskHomeOperations(service: service).reject(id)
            },
            pendingConfirmations: {
                let service = try await controller.makeConfiguredAIAssistantService(commandExecutor: commandExecutor)
                return try await AskHomeOperations(service: service).pendingConfirmations()
            }
        )
    }

    /// Truthful deterministic sample operations. They do not contact any
    /// provider, do not execute commands and do not invent a successful result.
    static func readOnlySample() -> AskHomeOperations {
        let error = AskHomeReadOnlySampleError()
        return AskHomeOperations(
            propose: { _ in
                throw error
            },
            approve: { _ in
                throw error
            },
            reject: { _ in
                throw error
            },
            pendingConfirmations: {
                []
            }
        )
    }
}

enum AskHomePromptValidation: Equatable, Sendable {
    case valid(String)
    case empty
}

struct AskHomeActionPresentation: Identifiable, Equatable, Sendable {
    /// Stable row identity inside one bounded confirmation (backend maximum
    /// is 10 actions). AIAction itself intentionally has no separate identity.
    var id: Int
    var deviceName: String
    var roomName: String?
    var commandSummary: String
    var isSensitive: Bool

    var targetSummary: String {
        if let roomName, !roomName.isEmpty {
            return "\(deviceName), \(roomName)"
        }
        return deviceName
    }

    /// Exact user-facing action summary. This string is not truncated: every
    /// device, room, command type and value needed for approval remains visible.
    var exactSummary: String {
        "\(commandSummary) — \(targetSummary)"
    }

    var accessibilityLabel: String {
        isSensitive ? "Sensitive action. \(exactSummary)" : exactSummary
    }
}

struct AskHomeConfirmationPresentation: Equatable, Sendable {
    var id: UUID
    var modelSummary: String
    var reasonText: String
    var expiryText: String
    /// Semantic expiry state carried separately from display copy. Views must
    /// never reverse-engineer state by comparing localized/user-facing text.
    var isExpired: Bool
    var actions: [AskHomeActionPresentation]
    var isBulk: Bool
    var includesSensitiveActions: Bool
    var queuePosition: Int
    var queueCount: Int

    var queueText: String? {
        guard queueCount > 1 else { return nil }
        return "Proposal \(queuePosition) of \(queueCount)"
    }
}

struct AskHomeConfirmationState: Equatable, Sendable {
    var confirmation: AIPendingConfirmation
    var presentation: AskHomeConfirmationPresentation
}

struct AskHomeResultPresentation: Identifiable, Equatable, Sendable {
    var id: Int
    var targetName: String?
    var roomName: String?
    var commandSummary: String
    var statusText: String

    var exactSummary: String {
        let target: String
        if let targetName, let roomName, !roomName.isEmpty {
            target = " — \(targetName), \(roomName)"
        } else {
            target = targetName.map { " — \($0)" } ?? ""
        }
        return "\(statusText): \(commandSummary)\(target)"
    }
}

struct AskHomeCompletion: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case executed
        case approved
        case rejected
    }

    var kind: Kind
    var title: String
    var summary: String
    var detail: String
    var results: [AskHomeResultPresentation]
    var remainingPendingConfirmationCount: Int
}

enum AskHomeFailureKind: String, Equatable, Sendable {
    case emptyPrompt
    case providerConfiguration
    case providerUnavailable
    case unsafeProposal
    case targetUnavailable
    case expired
    case approvalIncomplete
    case approvalValidationFailed
    case rejectionFailed
    case pendingRestoreFailed
    case readOnlySample
    case unknown
}

enum AskHomeFailureAction: String, Equatable, Sendable {
    case retryPendingRestore
    case openActivity
}

struct AskHomeFailure: Equatable, Sendable {
    var kind: AskHomeFailureKind
    var title: String
    var message: String
    var action: AskHomeFailureAction?
}

enum AskHomePhase: Equatable, Sendable {
    case idle
    case proposing(prompt: String)
    case confirmationRequired(AskHomeConfirmationState)
    case approving(AskHomeConfirmationState)
    case rejecting(AskHomeConfirmationState)
    case completed(AskHomeCompletion)
    case failed(AskHomeFailure)

    var isBusy: Bool {
        switch self {
        case .proposing, .approving, .rejecting:
            return true
        case .idle, .confirmationRequired, .completed, .failed:
            return false
        }
    }

    /// Whether a fresh proposal may start. A visible confirmation deliberately
    /// blocks a second proposal so the compact bar never becomes a queue-shaped
    /// chat feed or hides exactly which stored actions are being reviewed.
    var allowsNewProposal: Bool {
        switch self {
        case .proposing, .confirmationRequired, .approving, .rejecting:
            return false
        case .idle, .completed, .failed:
            return true
        }
    }

    var confirmationState: AskHomeConfirmationState? {
        switch self {
        case .confirmationRequired(let state), .approving(let state), .rejecting(let state):
            return state
        default:
            return nil
        }
    }
}

enum AskHomeFailureContext: String, Equatable, Sendable {
    case propose
    case approve
    case reject
    case restorePending
}

/// Pure reducer and presentation mapper for the one-shot command-planner UI.
///
/// It performs no I/O and constructs no live provider. All dates needed for
/// expiry/status decisions are explicit inputs, making duplicate prevention,
/// confirmation handling, result mapping and failure copy deterministic in tests.
enum AskHomeReducer {

    // MARK: Prompt validation and duplicate prevention

    static func validatePrompt(_ prompt: String) -> AskHomePromptValidation {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? .empty : .valid(trimmed)
    }

    static func canSubmit(prompt: String, phase: AskHomePhase) -> Bool {
        guard case .valid = validatePrompt(prompt) else { return false }
        return phase.allowsNewProposal
    }

    static func proposingPhase(prompt: String) -> AskHomePhase {
        .proposing(prompt: prompt)
    }

    // MARK: Proposal outcome mapping

    static func phase(
        for outcome: AICommandProposalOutcome,
        now: Date,
        queuePosition: Int = 1,
        queueCount: Int = 1,
        remainingPendingConfirmationCount: Int = 0,
        locale: Locale = .current
    ) -> AskHomePhase {
        switch outcome {
        case .executed(let summary, let results):
            return .completed(executionCompletion(
                kind: .executed,
                summary: summary,
                results: results,
                actions: nil,
                remainingPendingConfirmationCount: remainingPendingConfirmationCount,
                locale: locale
            ))
        case .confirmationRequired(let confirmation):
            return .confirmationRequired(confirmationState(
                confirmation,
                now: now,
                queuePosition: queuePosition,
                queueCount: queueCount,
                locale: locale
            ))
        }
    }

    static func confirmationState(
        _ confirmation: AIPendingConfirmation,
        now: Date,
        queuePosition: Int = 1,
        queueCount: Int = 1,
        locale: Locale = .current
    ) -> AskHomeConfirmationState {
        AskHomeConfirmationState(
            confirmation: confirmation,
            presentation: confirmationPresentation(
                confirmation,
                now: now,
                queuePosition: queuePosition,
                queueCount: queueCount,
                locale: locale
            )
        )
    }

    static func confirmationPresentation(
        _ confirmation: AIPendingConfirmation,
        now: Date,
        queuePosition: Int = 1,
        queueCount: Int = 1,
        locale: Locale = .current
    ) -> AskHomeConfirmationPresentation {
        let actions = confirmation.commands.enumerated().map { index, action in
            AskHomeActionPresentation(
                id: index,
                deviceName: SafeDisplayText.redacted(action.deviceName),
                roomName: action.roomName.map(SafeDisplayText.redacted),
                commandSummary: commandSummary(action.command, locale: locale),
                isSensitive: action.command.sensitivity == .sensitive
            )
        }
        let isBulk = confirmation.commands.count > 1
        let includesSensitive = actions.contains(where: \.isSensitive)
        return AskHomeConfirmationPresentation(
            id: confirmation.id,
            modelSummary: SafeDisplayText.concise(confirmation.summary, maximumLength: 180),
            reasonText: confirmationReasonText(actionCount: confirmation.commands.count, isBulk: isBulk, includesSensitiveActions: includesSensitive),
            expiryText: expiryText(expiresAt: confirmation.expiresAt, now: now),
            isExpired: confirmation.expiresAt <= now,
            actions: actions,
            isBulk: isBulk,
            includesSensitiveActions: includesSensitive,
            queuePosition: queuePosition,
            queueCount: queueCount
        )
    }

    static func confirmationReasonText(actionCount: Int, isBulk: Bool, includesSensitiveActions: Bool) -> String {
        switch (isBulk, includesSensitiveActions) {
        case (true, true):
            return "Approval is required because this proposal includes \(actionCount) actions and sensitive commands."
        case (true, false):
            return "Approval is required because this proposal includes \(actionCount) actions."
        case (false, true):
            return "Approval is required because this proposal includes a sensitive action."
        case (false, false):
            return "Approval is required before any proposed action runs."
        }
    }

    /// Static absolute expiry copy. It remains truthful while displayed and
    /// therefore does not need a countdown timer. Backend expiry remains lazy;
    /// approval/rejection failures are mapped honestly if the deadline passes.
    static func expiryText(expiresAt: Date, now: Date) -> String {
        if expiresAt <= now {
            return "Expired"
        }
        let formatter = DateFormatter()
        formatter.dateStyle = Calendar.current.isDate(expiresAt, inSameDayAs: now) ? .none : .short
        formatter.timeStyle = .short
        return "Expires at \(formatter.string(from: expiresAt))"
    }

    /// Deterministic visible order for durable pending confirmations: nearest
    /// expiry first, then creation time, then UUID for a total stable order.
    /// Already non-pending or locally expired values are excluded; backend APIs
    /// remain responsible for lazily persisting expiry transitions.
    static func orderedPendingConfirmations(
        _ confirmations: [AIPendingConfirmation],
        now: Date
    ) -> [AIPendingConfirmation] {
        confirmations
            .filter { $0.status == .pending && $0.expiresAt > now }
            .sorted { left, right in
                if left.expiresAt != right.expiresAt {
                    return left.expiresAt < right.expiresAt
                }
                if left.createdAt != right.createdAt {
                    return left.createdAt < right.createdAt
                }
                return left.id.uuidString < right.id.uuidString
            }
    }

    // MARK: Approval/rejection completion mapping

    static func approvalCompletion(
        confirmation: AIPendingConfirmation,
        results: [CommandResult],
        remainingPendingConfirmationCount: Int,
        locale: Locale = .current
    ) -> AskHomeCompletion {
        executionCompletion(
            kind: .approved,
            summary: confirmation.summary,
            results: results,
            actions: confirmation.commands,
            remainingPendingConfirmationCount: remainingPendingConfirmationCount,
            locale: locale
        )
    }

    static func rejectionCompletion(
        confirmation: AIPendingConfirmation,
        remainingPendingConfirmationCount: Int
    ) -> AskHomeCompletion {
        AskHomeCompletion(
            kind: .rejected,
            title: "Proposal rejected",
            summary: SafeDisplayText.concise(confirmation.summary, maximumLength: 180),
            detail: "No commands were run.",
            results: [],
            remainingPendingConfirmationCount: remainingPendingConfirmationCount
        )
    }

    static func executionCompletion(
        kind: AskHomeCompletion.Kind,
        summary: String,
        results: [CommandResult],
        actions: [AIAction]?,
        remainingPendingConfirmationCount: Int,
        locale: Locale = .current
    ) -> AskHomeCompletion {
        let cleanedSummary = SafeDisplayText.concise(summary, maximumLength: 180)
        let presentations = resultPresentations(results: results, actions: actions, locale: locale)

        guard !results.isEmpty else {
            return AskHomeCompletion(
                kind: kind,
                title: "No device changes needed",
                summary: cleanedSummary,
                detail: cleanedSummary.isEmpty ? "The planner didn’t propose any device actions." : "No commands were run.",
                results: [],
                remainingPendingConfirmationCount: remainingPendingConfirmationCount
            )
        }

        let completedCount = results.filter { $0.status == .completed }.count
        let acceptedCount = results.filter { $0.status == .accepted }.count
        let rejectedCount = results.filter { $0.status == .rejected }.count

        let title: String
        let detail: String
        if rejectedCount > 0 {
            title = "Command execution didn’t finish"
            detail = "Check Activity before trying again."
        } else if acceptedCount > 0 {
            title = results.count == 1 ? "Command sent" : "Commands sent"
            detail = "The device hasn’t confirmed completion yet. Check Activity before trying again."
        } else if completedCount == results.count {
            switch kind {
            case .approved:
                title = results.count == 1 ? "Approved action completed" : "Approved actions completed"
            case .executed:
                title = results.count == 1 ? "Command completed" : "Commands completed"
            case .rejected:
                title = "Proposal rejected"
            }
            detail = "Only the proposed actions were run."
        } else {
            title = "Execution finished"
            detail = "Check Activity for the final device state."
        }

        return AskHomeCompletion(
            kind: kind,
            title: title,
            summary: cleanedSummary,
            detail: detail,
            results: presentations,
            remainingPendingConfirmationCount: remainingPendingConfirmationCount
        )
    }

    static func resultPresentations(results: [CommandResult], actions: [AIAction]?, locale: Locale = .current) -> [AskHomeResultPresentation] {
        results.enumerated().map { index, result in
            // Approval execution is sequential, so the index pairing is exact
            // when the full action array is available. Immediate one-command
            // outcomes do not carry device display names in CommandResult; the
            // target is intentionally omitted rather than reconstructed or
            // exposing a canonical device ID as user copy.
            let action: AIAction?
            if let actions, actions.indices.contains(index) {
                action = actions[index]
            } else {
                action = nil
            }
            return AskHomeResultPresentation(
                id: index,
                targetName: action.map { SafeDisplayText.redacted($0.deviceName) },
                roomName: action.flatMap(\.roomName).map(SafeDisplayText.redacted),
                commandSummary: commandSummary(result.command, locale: locale),
                statusText: statusText(for: result.status)
            )
        }
    }

    static func statusText(for status: CommandResultStatus) -> String {
        switch status {
        case .accepted: return "Command sent"
        case .completed: return "Completed"
        case .rejected: return "Rejected"
        }
    }

    // MARK: Exact command summaries

    static func commandSummary(_ command: DeviceCommand, locale: Locale = .current) -> String {
        switch command {
        case .setPower(let on):
            return on ? "Turn on" : "Turn off"
        case .setBrightness(let percent):
            return "Set brightness to \(percent)%"
        case .setColorHSV(let hue, let saturation, let brightness):
            var text = "Set colour to hue \(hue)°, saturation \(saturation)%"
            if let brightness {
                text += ", brightness \(brightness)%"
            }
            return text
        case .setColorTemperature(let kelvin, let brightness):
            var text = "Set colour temperature to \(kelvin)K"
            if let brightness {
                text += " at \(brightness)% brightness"
            }
            return text
        case .setLightEffect(let effectID):
            return "Set light effect to \(SafeDisplayText.redacted(effectID))"
        case .clearLightEffect:
            return "Clear light effect"
        case .setThermostatSetpoint(let celsius):
            return "Set heating to \(decimalText(celsius, locale: locale))°C"
        case .setThermostatMode(let mode):
            return "Set heating mode to \(mode.rawValue)"
        case .startHeatingBoost(let minutes, let targetCelsius):
            return "Boost heating to \(decimalText(targetCelsius, locale: locale))°C for \(minutes) minutes"
        case .stopHeatingBoost:
            return "Stop heating boost"
        case .setHeatOnDemand(let enabled):
            return enabled ? "Enable Heat on Demand" : "Disable Heat on Demand"
        case .setHotWaterMode(let mode):
            return "Set hot water mode to \(mode.rawValue)"
        case .startHotWaterBoost(let minutes):
            return "Boost hot water for \(minutes) minutes"
        case .stopHotWaterBoost:
            return "Stop hot water boost"
        case .setCameraLight(let on):
            return on ? "Turn camera light on" : "Turn camera light off"
        case .setSiren(let on):
            return on ? "Turn siren on" : "Turn siren off"
        }
    }

    /// Exact compact locale-aware decimal text. Formatters are constructed in
    /// this pure mapping layer, never in a SwiftUI `body`; fifteen fractional
    /// digits preserve meaningful Double precision rather than silently
    /// rounding a stored proposal to a fixed two-place approximation.
    static func decimalText(_ value: Double, locale: Locale = .current) -> String {
        guard value.isFinite else { return String(value) }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 15
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    // MARK: Failure mapping

    static func emptyPromptFailure() -> AskHomeFailure {
        AskHomeFailure(
            kind: .emptyPrompt,
            title: "Type a command first",
            message: "For example, ask HOMEos to turn off a light.",
            action: nil
        )
    }

    static func failure(
        for error: Error,
        context: AskHomeFailureContext,
        now: Date,
        confirmation: AIPendingConfirmation? = nil
    ) -> AskHomeFailure {
        if let confirmation, confirmation.expiresAt <= now, context == .approve || context == .reject {
            return expiredFailure()
        }

        if error is AskHomeReadOnlySampleError {
            return AskHomeFailure(
                kind: .readOnlySample,
                title: "Sample UI is read-only",
                message: "Ask HOMEos is shown here only to validate the shell layout. No AI provider was contacted and no device command was sent.",
                action: nil
            )
        }

        if error is CommandValidationError || error is AICommandParseError {
            if context == .approve {
                // Backend approval validates before persisting the approval or
                // executing the first command, so this failure cannot indicate
                // partial execution.
                return approvalValidationFailure()
            }
            return AskHomeFailure(
                kind: .unsafeProposal,
                title: "That proposal wasn’t safe to run",
                message: "HOMEos couldn’t validate the proposed device actions. Try a simpler, more specific command.",
                action: nil
            )
        }

        if let providerError = error as? AIProviderError {
            switch providerError {
            case .httpStatus(let status, _) where status == 401 || status == 403:
                return providerConfigurationFailure()
            case .httpStatus, .invalidResponse:
                return providerUnavailableFailure(context: context)
            }
        }

        if let homeCoreError = error as? HomeCoreError {
            switch homeCoreError {
            case .notConfigured:
                return providerConfigurationFailure()
            case .authenticationRequired, .authenticationFailed:
                return providerConfigurationFailure()
            case .network, .timeout:
                return providerUnavailableFailure(context: context)
            case .deviceUnavailable:
                if context == .approve {
                    // Target revalidation also occurs before approval is
                    // persisted or execution begins.
                    return approvalValidationFailure()
                }
                return AskHomeFailure(
                    kind: .targetUnavailable,
                    title: "The target device changed",
                    message: "Check the dashboard, then try again.",
                    action: nil
                )
            case .commandRejected(let message):
                let lowered = message.lowercased()
                if lowered.contains("expired") {
                    return expiredFailure()
                }
                if context == .approve {
                    return approvalIncompleteFailure()
                }
                if context == .reject {
                    return rejectionFailure()
                }
                // In the one-shot immediate-execution path, `commandRejected`
                // can also be thrown after a device command was attempted.
                // Treat it as an unknown execution outcome rather than an
                // unsafe-plan validation failure so the user checks durable
                // Activity before retrying.
                return genericFailure(context: context)
            case .unsupported, .invalidResponse:
                return unsafeProposalFailure()
            case .persistence:
                if context == .restorePending {
                    return pendingRestoreFailure()
                }
                if context == .reject {
                    return rejectionFailure()
                }
                return genericFailure(context: context)
            }
        }

        return genericFailure(context: context)
    }

    private static func providerConfigurationFailure() -> AskHomeFailure {
        AskHomeFailure(
            kind: .providerConfiguration,
            title: "Ask HOMEos isn’t ready",
            message: "Check the AI provider settings, then try again.",
            action: nil
        )
    }

    private static func providerUnavailableFailure(context: AskHomeFailureContext) -> AskHomeFailure {
        if context == .approve {
            return approvalIncompleteFailure()
        }
        return AskHomeFailure(
            kind: .providerUnavailable,
            title: "Ask HOMEos couldn’t answer",
            message: "The AI provider couldn’t be reached. Check the connection, then try again.",
            action: nil
        )
    }

    private static func unsafeProposalFailure() -> AskHomeFailure {
        AskHomeFailure(
            kind: .unsafeProposal,
            title: "That proposal wasn’t safe to run",
            message: "HOMEos couldn’t validate the proposed device actions. Try a simpler, more specific command.",
            action: nil
        )
    }

    private static func expiredFailure() -> AskHomeFailure {
        AskHomeFailure(
            kind: .expired,
            title: "This proposal expired",
            message: "Ask HOMEos again if you still want those changes.",
            action: nil
        )
    }

    private static func approvalIncompleteFailure() -> AskHomeFailure {
        AskHomeFailure(
            kind: .approvalIncomplete,
            title: "Approval didn’t finish",
            message: "Approval may already be recorded. Depending on where execution stopped, some earlier actions may already have run. Check Activity before trying again.",
            action: .openActivity
        )
    }

    private static func approvalValidationFailure() -> AskHomeFailure {
        AskHomeFailure(
            kind: .approvalValidationFailed,
            title: "The proposal no longer matches your home",
            message: "The proposal wasn’t approved and no commands were run. Check pending proposals to review or reject it.",
            action: .retryPendingRestore
        )
    }

    private static func rejectionFailure() -> AskHomeFailure {
        AskHomeFailure(
            kind: .rejectionFailed,
            title: "The proposal couldn’t be rejected",
            message: "Check pending proposals and try again. Expired proposals can’t run.",
            action: .retryPendingRestore
        )
    }

    private static func pendingRestoreFailure() -> AskHomeFailure {
        AskHomeFailure(
            kind: .pendingRestoreFailed,
            title: "Pending proposals couldn’t be checked",
            message: "Try again.",
            action: .retryPendingRestore
        )
    }

    private static func genericFailure(context: AskHomeFailureContext) -> AskHomeFailure {
        switch context {
        case .propose:
            return AskHomeFailure(
                kind: .unknown,
                title: "Ask HOMEos couldn’t finish",
                message: "No confirmed result was returned. Check Activity before trying again.",
                action: .openActivity
            )
        case .approve:
            return approvalIncompleteFailure()
        case .reject:
            return rejectionFailure()
        case .restorePending:
            return pendingRestoreFailure()
        }
    }
}
