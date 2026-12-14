import Testing
import Foundation
import HomeCore
@testable import HOMEos

/// Pure reducer/presentation tests for exact one-shot command summaries,
/// sensitive/bulk approval visibility, execution result honesty, deterministic
/// pending ordering and non-secret actionable failure copy.
struct AskHomePresentationTests {

    private let now = Date(timeIntervalSince1970: 1_749_988_800)

    private func action(
        device: String = "Kitchen Lamp",
        room: String? = "Kitchen",
        command: DeviceCommand
    ) -> AIAction {
        AIAction(
            deviceID: DeviceID(rawValue: "test.\(device)"),
            deviceName: device,
            roomName: room,
            command: command
        )
    }

    private func confirmation(
        commands: [AIAction],
        status: AIConfirmationStatus = .pending,
        createdOffset: TimeInterval = 0,
        expiryOffset: TimeInterval = 300,
        id: String = "00000000-0000-0000-0000-000000000010"
    ) -> AIPendingConfirmation {
        AIPendingConfirmation(
            id: UUID(uuidString: id)!,
            createdAt: now.addingTimeInterval(createdOffset),
            expiresAt: now.addingTimeInterval(expiryOffset),
            summary: "Turn devices off",
            commands: commands,
            status: status
        )
    }

    // MARK: Prompt validation

    @Test func promptValidationTrimsWhitespaceAndRejectsEmptyInput() {
        #expect(AskHomeReducer.validatePrompt("  turn off the lamp  ") == .valid("turn off the lamp"))
        #expect(AskHomeReducer.validatePrompt("") == .empty)
        #expect(AskHomeReducer.validatePrompt(" \n\t ") == .empty)

        #expect(AskHomeReducer.canSubmit(prompt: "turn off lamp", phase: .idle))
        #expect(AskHomeReducer.canSubmit(prompt: "   ", phase: .idle) == false)
        #expect(AskHomeReducer.canSubmit(prompt: "turn off lamp", phase: .proposing(prompt: "other")) == false)
    }

    // MARK: Exact action summaries

    @Test func everyDeviceCommandHasExactUserFacingSummary() {
        let expectations: [(DeviceCommand, String)] = [
            (.setPower(true), "Turn on"),
            (.setPower(false), "Turn off"),
            (.setBrightness(percent: 60), "Set brightness to 60%"),
            (.setColorHSV(hue: 120, saturation: 80, brightness: 55), "Set colour to hue 120°, saturation 80%, brightness 55%"),
            (.setColorHSV(hue: 120, saturation: 80, brightness: nil), "Set colour to hue 120°, saturation 80%"),
            (.setColorTemperature(kelvin: 2_700, brightness: 40), "Set colour temperature to 2700K at 40% brightness"),
            (.setColorTemperature(kelvin: 2_700, brightness: nil), "Set colour temperature to 2700K"),
            (.setLightEffect(effectID: "rainbow"), "Set light effect to rainbow"),
            (.clearLightEffect, "Clear light effect"),
            (.setThermostatSetpoint(celsius: 21.5), "Set heating to 21.5°C"),
            (.setThermostatMode(.heat), "Set heating mode to heat"),
            (.startHeatingBoost(minutes: 30, targetCelsius: 22), "Boost heating to 22°C for 30 minutes"),
            (.stopHeatingBoost, "Stop heating boost"),
            (.setHeatOnDemand(true), "Enable Heat on Demand"),
            (.setHeatOnDemand(false), "Disable Heat on Demand"),
            (.setHotWaterMode(.schedule), "Set hot water mode to schedule"),
            (.startHotWaterBoost(minutes: 45), "Boost hot water for 45 minutes"),
            (.stopHotWaterBoost, "Stop hot water boost"),
            (.setCameraLight(true), "Turn camera light on"),
            (.setCameraLight(false), "Turn camera light off"),
            (.setSiren(true), "Turn siren on"),
            (.setSiren(false), "Turn siren off")
        ]

        for (command, expected) in expectations {
            #expect(AskHomeReducer.commandSummary(command, locale: Locale(identifier: "en_US_POSIX")) == expected)
        }
    }

    @Test func decimalCommandTextPreservesExactValuesWithoutTrailingZeroes() {
        let posix = Locale(identifier: "en_US_POSIX")
        #expect(AskHomeReducer.decimalText(21.5, locale: posix) == "21.5")
        #expect(AskHomeReducer.decimalText(20, locale: posix) == "20")
        #expect(AskHomeReducer.decimalText(19.25, locale: posix) == "19.25")
        // Exact approval copy must not round a stored command to two places.
        #expect(AskHomeReducer.decimalText(21.555, locale: posix) == "21.555")
    }

    // MARK: Confirmation visibility

    @Test func sensitiveBulkConfirmationShowsExactDeviceCommandListAndReason() {
        let pending = confirmation(commands: [
            action(device: "Hall Thermostat", room: "Hallway", command: .setThermostatSetpoint(celsius: 21.5)),
            action(device: "Kitchen Lamp", room: "Kitchen", command: .setPower(false))
        ])

        let presentation = AskHomeReducer.confirmationPresentation(
            pending,
            now: now,
            queuePosition: 1,
            queueCount: 2,
            locale: Locale(identifier: "en_US_POSIX")
        )

        #expect(presentation.isBulk)
        #expect(presentation.includesSensitiveActions)
        #expect(presentation.reasonText == "Approval is required because this proposal includes 2 actions and sensitive commands.")
        #expect(presentation.actions.count == 2)
        #expect(presentation.actions[0].isSensitive)
        #expect(presentation.actions[0].exactSummary == "Set heating to 21.5°C — Hall Thermostat, Hallway")
        #expect(presentation.actions[1].exactSummary == "Turn off — Kitchen Lamp, Kitchen")
        #expect(presentation.actions[0].accessibilityLabel.hasPrefix("Sensitive action."))
        #expect(presentation.queueText == "Proposal 1 of 2")
        #expect(presentation.expiryText.hasPrefix("Expires at "))
    }

    @Test func providerModelSummaryIsBoundedWhileExactActionsAreNot() {
        var longSummaryConfirmation = confirmation(commands: [action(command: .setPower(false))])
        longSummaryConfirmation.summary = String(repeating: "Turn off every lamp in the house. ", count: 20)
        let presentation = AskHomeReducer.confirmationPresentation(longSummaryConfirmation, now: now)
        #expect(presentation.modelSummary.count <= 180)
        #expect(presentation.modelSummary.hasSuffix("…"))
        #expect(presentation.actions[0].exactSummary.hasSuffix("…") == false)
    }

    @Test func confirmationReasonDistinguishesBulkSensitiveAndBackendFallback() {
        #expect(AskHomeReducer.confirmationReasonText(actionCount: 3, isBulk: true, includesSensitiveActions: false) == "Approval is required because this proposal includes 3 actions.")
        #expect(AskHomeReducer.confirmationReasonText(actionCount: 1, isBulk: false, includesSensitiveActions: true) == "Approval is required because this proposal includes a sensitive action.")
        #expect(AskHomeReducer.confirmationReasonText(actionCount: 1, isBulk: false, includesSensitiveActions: false) == "Approval is required before any proposed action runs.")
    }

    @Test func expiryCopyIsAbsoluteOrExpiredSoItDoesNotRequireATimer() {
        #expect(AskHomeReducer.expiryText(expiresAt: now.addingTimeInterval(300), now: now).hasPrefix("Expires at "))
        #expect(AskHomeReducer.expiryText(expiresAt: now, now: now) == "Expired")
        #expect(AskHomeReducer.expiryText(expiresAt: now.addingTimeInterval(-1), now: now) == "Expired")
    }

    @Test func confirmationPresentationCarriesSemanticExpiryStateSeparatelyFromCopy() {
        let active = AskHomeReducer.confirmationPresentation(
            confirmation(commands: [action(command: .setPower(false))], expiryOffset: 300),
            now: now
        )
        #expect(active.expiryText.hasPrefix("Expires at "))
        #expect(active.isExpired == false)

        let expired = AskHomeReducer.confirmationPresentation(
            confirmation(commands: [action(command: .setPower(false))], expiryOffset: -1),
            now: now
        )
        #expect(expired.expiryText == "Expired")
        #expect(expired.isExpired)
    }

    @Test func exactActionRowsAreRedactedButNotTruncated() {
        let longRoom = String(repeating: "Very long room name ", count: 12).trimmingCharacters(in: .whitespaces)
        let action = action(device: "Kitchen  Lamp", room: longRoom, command: .setPower(false))
        let presentation = AskHomeReducer.confirmationPresentation(confirmation(commands: [action]), now: now)
        #expect(presentation.actions[0].deviceName == "Kitchen  Lamp")
        #expect(presentation.actions[0].roomName == longRoom)
        #expect(presentation.actions[0].exactSummary.contains(longRoom))
        #expect(presentation.actions[0].exactSummary.hasSuffix("…") == false)
    }

    // MARK: Execution outcomes

    @Test func immediateCompletedExecutionIsTruthfulAndIncludesCommandResult() {
        let result = CommandResult(
            deviceID: DeviceID(rawValue: "test.lamp"),
            command: .setPower(false),
            status: .completed,
            completedAt: now
        )
        let completion = AskHomeReducer.executionCompletion(
            kind: .executed,
            summary: "Turn off Kitchen Lamp",
            results: [result],
            actions: nil,
            remainingPendingConfirmationCount: 0
        )

        #expect(completion.title == "Command completed")
        #expect(completion.detail == "Only the proposed actions were run.")
        #expect(completion.results.count == 1)
        #expect(completion.results[0].statusText == "Completed")
        #expect(completion.results[0].commandSummary == "Turn off")
        // Immediate CommandResult has no device display name; the UI must not
        // expose a canonical/raw device ID as a substitute user-facing target.
        #expect(completion.results[0].targetName == nil)
    }

    @Test func acceptedExecutionDoesNotClaimConfirmedCompletion() {
        let result = CommandResult(
            deviceID: DeviceID(rawValue: "test.lamp"),
            command: .setPower(true),
            status: .accepted,
            completedAt: now
        )
        let completion = AskHomeReducer.executionCompletion(
            kind: .executed,
            summary: "Turn on lamp",
            results: [result],
            actions: nil,
            remainingPendingConfirmationCount: 0
        )
        #expect(completion.title == "Command sent")
        #expect(completion.detail.contains("hasn’t confirmed completion"))
        #expect(completion.detail.contains("Check Activity"))
    }

    @Test func immediateCompletionPreservesRemainingDurablePendingCount() {
        let outcome = AICommandProposalOutcome.executed(summary: "Turn on lamp", results: [])
        guard case .completed(let completion) = AskHomeReducer.phase(
            for: outcome,
            now: now,
            remainingPendingConfirmationCount: 2
        ) else {
            Issue.record("Expected immediate completion")
            return
        }
        #expect(completion.remainingPendingConfirmationCount == 2)
    }

    @Test func noCommandOutcomeIsAnInformationalNoOpNotAConversation() {
        let completion = AskHomeReducer.executionCompletion(
            kind: .executed,
            summary: "No device changes are needed",
            results: [],
            actions: nil,
            remainingPendingConfirmationCount: 0
        )
        #expect(completion.title == "No device changes needed")
        #expect(completion.detail == "No commands were run.")
        #expect(completion.results.isEmpty)
    }

    @Test func approvalResultsPairSequentiallyWithExactStoredActions() {
        let actions = [
            action(device: "Hall Thermostat", room: "Hallway", command: .setThermostatSetpoint(celsius: 21)),
            action(device: "Kitchen Lamp", room: "Kitchen", command: .setPower(false))
        ]
        let pending = confirmation(commands: actions)
        let results = actions.map {
            CommandResult(deviceID: $0.deviceID, command: $0.command, status: .completed, completedAt: now)
        }

        let completion = AskHomeReducer.approvalCompletion(
            confirmation: pending,
            results: results,
            remainingPendingConfirmationCount: 1,
            locale: Locale(identifier: "en_US_POSIX")
        )
        #expect(completion.title == "Approved actions completed")
        #expect(completion.remainingPendingConfirmationCount == 1)
        #expect(completion.results.map(\.targetName) == ["Hall Thermostat", "Kitchen Lamp"])
        #expect(completion.results[0].exactSummary == "Completed: Set heating to 21°C — Hall Thermostat, Hallway")
    }

    @Test func rejectionCompletionSaysNoCommandsRan() {
        let pending = confirmation(commands: [action(command: .setPower(false))])
        let completion = AskHomeReducer.rejectionCompletion(confirmation: pending, remainingPendingConfirmationCount: 0)
        #expect(completion.kind == .rejected)
        #expect(completion.title == "Proposal rejected")
        #expect(completion.detail == "No commands were run.")
        #expect(completion.results.isEmpty)
    }

    // MARK: Pending ordering

    @Test func pendingConfirmationsAreFilteredAndOrderedDeterministically() {
        let soon = confirmation(commands: [], expiryOffset: 60, id: "00000000-0000-0000-0000-0000000000B0")
        let later = confirmation(commands: [], expiryOffset: 300, id: "00000000-0000-0000-0000-0000000000A0")
        let expired = confirmation(commands: [], expiryOffset: -1, id: "00000000-0000-0000-0000-0000000000C0")
        let rejected = confirmation(commands: [], status: .rejected, expiryOffset: 30, id: "00000000-0000-0000-0000-0000000000D0")

        let ordered = AskHomeReducer.orderedPendingConfirmations([later, expired, rejected, soon], now: now)
        #expect(ordered.map(\.id) == [soon.id, later.id])
    }

    // MARK: Failure mapping and secret safety

    @Test func validationAndMalformedProviderOutputAreUnsafeProposalFailures() {
        let validation = AskHomeReducer.failure(
            for: CommandValidationError.invalidValue("Brightness must be 1...100 percent"),
            context: .propose,
            now: now
        )
        #expect(validation.kind == .unsafeProposal)
        #expect(validation.message.contains("simpler, more specific command"))
        #expect(validation.message.contains("1...100") == false)

        let malformed = AskHomeReducer.failure(
            for: AICommandParseError.unsupportedType("secretTool"),
            context: .propose,
            now: now
        )
        #expect(malformed.kind == .unsafeProposal)
        #expect(malformed.message.contains("secretTool") == false)
    }

    @Test func providerFailuresNeverEchoEndpointOrKeyMaterial() {
        let secretText = "https://provider.example/internal api_key=sk-testsecret123456 Bearer very-secret-token"
        let failure = AskHomeReducer.failure(
            for: AIProviderError.httpStatus(500, secretText),
            context: .propose,
            now: now
        )
        #expect(failure.kind == .providerUnavailable)
        #expect(failure.title.contains("https://") == false)
        #expect(failure.message.contains("provider.example") == false)
        #expect(failure.message.contains("sk-testsecret123456") == false)
        #expect(failure.message.contains("very-secret-token") == false)
        #expect(failure.message.contains("Check the connection"))
    }

    @Test func immediateCommandRejectionDoesNotMisrepresentExecutionAsUnsafePlanning() {
        let failure = AskHomeReducer.failure(
            for: HomeCoreError.commandRejected("AI command was rejected"),
            context: .propose,
            now: now
        )
        #expect(failure.kind == .unknown)
        #expect(failure.action == .openActivity)
        #expect(failure.message.contains("Check Activity"))
        #expect(failure.message.contains("simpler, more specific") == false)
    }

    @Test func providerAuthenticationAndConfigurationFailuresAreActionableWithoutKeyDetails() {
        let provider = AskHomeReducer.failure(
            for: AIProviderError.httpStatus(401, "api_key=sk-testsecret123456"),
            context: .propose,
            now: now
        )
        #expect(provider.kind == .providerConfiguration)
        #expect(provider.message == "Check the AI provider settings, then try again.")
        #expect(provider.message.contains("sk-testsecret123456") == false)

        let backend = AskHomeReducer.failure(
            for: HomeCoreError.notConfigured("No AI provider"),
            context: .propose,
            now: now
        )
        #expect(backend.kind == .providerConfiguration)
    }

    @Test func approvalRevalidationFailureDoesNotImplyPartialExecution() {
        let failure = AskHomeReducer.failure(
            for: CommandValidationError.invalidValue("Unsupported mode"),
            context: .approve,
            now: now,
            confirmation: confirmation(commands: [action(command: .setThermostatMode(.heat))])
        )
        #expect(failure.kind == .approvalValidationFailed)
        #expect(failure.action == .retryPendingRestore)
        #expect(failure.message.contains("no commands were run"))
        #expect(failure.message.contains("may already have run") == false)
    }

    @Test func expiryAndApprovalFailureStatesAreExplicitAndActionable() {
        let pending = confirmation(commands: [action(command: .setPower(false))], expiryOffset: -1)
        let expired = AskHomeReducer.failure(
            for: HomeCoreError.commandRejected("AI confirmation has expired"),
            context: .approve,
            now: now,
            confirmation: pending
        )
        #expect(expired.kind == .expired)
        #expect(expired.message == "Ask HOMEos again if you still want those changes.")

        let incomplete = AskHomeReducer.failure(
            for: HomeCoreError.network("adapter endpoint https://lan.example token=abc123"),
            context: .approve,
            now: now,
            confirmation: confirmation(commands: [action(command: .setPower(false))])
        )
        #expect(incomplete.kind == .approvalIncomplete)
        #expect(incomplete.action == .openActivity)
        #expect(incomplete.message.contains("may already have run"))
        #expect(incomplete.message.contains("https://") == false)
        #expect(incomplete.message.contains("abc123") == false)
    }

    @Test func restoreAndRejectionFailuresHaveRetryOrientedCopy() {
        let restore = AskHomeReducer.failure(
            for: HomeCoreError.persistence("database failed"),
            context: .restorePending,
            now: now
        )
        #expect(restore.kind == .pendingRestoreFailed)
        #expect(restore.action == .retryPendingRestore)
        #expect(restore.message == "Try again.")

        let rejection = AskHomeReducer.failure(
            for: HomeCoreError.persistence("database failed"),
            context: .reject,
            now: now
        )
        #expect(rejection.kind == .rejectionFailed)
        #expect(rejection.action == .retryPendingRestore)
        #expect(rejection.message.contains("Expired proposals can’t run"))
    }
}
