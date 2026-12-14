import Foundation
import HomeCore
import Testing
@testable import HOMEos

/// Pins the conservative iPadOS-15 assistive-transition policy: busy states
/// get one concise announcement, while structural confirmation/outcome changes
/// move focus once instead of speaking duplicate announcements.
struct AskHomeAccessibilityTests {
    private let now = Date(timeIntervalSince1970: 1_749_988_800)

    private func confirmationState() -> AskHomeConfirmationState {
        let action = AIAction(
            deviceID: DeviceID(rawValue: "test.kitchen-lamp"),
            deviceName: "Kitchen Lamp",
            roomName: "Kitchen",
            command: .setPower(false)
        )
        let confirmation = AIPendingConfirmation(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000010")!,
            createdAt: now,
            expiresAt: now.addingTimeInterval(300),
            summary: "Turn off Kitchen Lamp",
            commands: [action],
            status: .pending
        )
        return AskHomeReducer.confirmationState(confirmation, now: now)
    }

    @Test func busyPhasesHaveConciseAnnouncementsAndNoFocusJump() {
        let state = confirmationState()

        #expect(
            AskHomeAccessibility.announcementText(for: .proposing(prompt: "turn off the lamp"))
                == "Checking devices. HOMEos is preparing one proposal. Nothing runs automatically."
        )
        #expect(
            AskHomeAccessibility.announcementText(for: .approving(state))
                == "Applying approved actions."
        )
        #expect(
            AskHomeAccessibility.announcementText(for: .rejecting(state))
                == "Rejecting proposal."
        )

        #expect(AskHomeAccessibility.shouldMoveFocus(for: .proposing(prompt: "turn off the lamp")) == false)
        #expect(AskHomeAccessibility.shouldMoveFocus(for: .approving(state)) == false)
        #expect(AskHomeAccessibility.shouldMoveFocus(for: .rejecting(state)) == false)
    }

    @Test func structuralPhasesUseFocusRatherThanDuplicateAnnouncements() {
        let state = confirmationState()
        let completion = AskHomeCompletion(
            kind: .executed,
            title: "Command completed",
            summary: "Turn off Kitchen Lamp",
            detail: "Only the proposed actions were run.",
            results: [],
            remainingPendingConfirmationCount: 0
        )
        let failure = AskHomeReducer.emptyPromptFailure()

        #expect(AskHomeAccessibility.announcementText(for: .confirmationRequired(state)) == nil)
        #expect(AskHomeAccessibility.announcementText(for: .completed(completion)) == nil)
        #expect(AskHomeAccessibility.announcementText(for: .failed(failure)) == nil)
        #expect(AskHomeAccessibility.announcementText(for: .idle) == nil)

        #expect(AskHomeAccessibility.focusPart(for: .confirmationRequired(state)) == .confirmationPanel)
        #expect(AskHomeAccessibility.focusPart(for: .completed(completion)) == .outcomePanel)
        #expect(AskHomeAccessibility.focusPart(for: .failed(failure)) == .outcomePanel)
        #expect(AskHomeAccessibility.focusPart(for: .idle) == .promptEditor)

        #expect(AskHomeAccessibility.shouldMoveFocus(for: .confirmationRequired(state)))
        #expect(AskHomeAccessibility.shouldMoveFocus(for: .completed(completion)))
        #expect(AskHomeAccessibility.shouldMoveFocus(for: .failed(failure)))
        #expect(AskHomeAccessibility.shouldMoveFocus(for: .idle))
    }

    @Test func everyPhaseHasAnExplicitFocusIdentityDecision() {
        let state = confirmationState()
        #expect(AskHomeAccessibility.focusPart(for: .proposing(prompt: "test")) == nil)
        #expect(AskHomeAccessibility.focusPart(for: .approving(state)) == .confirmationPanel)
        #expect(AskHomeAccessibility.focusPart(for: .rejecting(state)) == .confirmationPanel)
    }
}
