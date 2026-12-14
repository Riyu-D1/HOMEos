import Foundation

/// Focus targets inside the compact Ask HOMEos bar. These are deliberately
/// coarse panel identities rather than one target per dynamic row: moving
/// focus to the panel heading gives assistive technology a stable recovery
/// point when the control that initiated a phase transition disappears.
enum AskHomeAccessibilityFocusPart: String, Hashable, Sendable {
    case promptEditor
    case confirmationPanel
    case outcomePanel
}

/// Pure assistive-transition policy for the one-shot command bar.
///
/// Busy/progress states receive exactly one short announcement when the phase
/// changes. Structural confirmation/outcome states instead move focus to their
/// visible heading; doing both would duplicate speech. Returning to idle moves
/// focus back to the prompt editor only when this is an actual phase transition
/// (for example after Dismiss), never merely because the bar rendered initially.
enum AskHomeAccessibility {
    static func announcementText(for phase: AskHomePhase) -> String? {
        switch phase {
        case .proposing:
            return "Checking devices. HOMEos is preparing one proposal. Nothing runs automatically."
        case .approving:
            return "Applying approved actions."
        case .rejecting:
            return "Rejecting proposal."
        case .idle, .confirmationRequired, .completed, .failed:
            return nil
        }
    }

    static func focusPart(for phase: AskHomePhase) -> AskHomeAccessibilityFocusPart? {
        switch phase {
        case .idle:
            return .promptEditor
        case .proposing:
            return nil
        case .confirmationRequired, .approving, .rejecting:
            return .confirmationPanel
        case .completed, .failed:
            return .outcomePanel
        }
    }

    static func shouldMoveFocus(for phase: AskHomePhase) -> Bool {
        switch phase {
        case .idle, .confirmationRequired, .completed, .failed:
            return true
        case .proposing, .approving, .rejecting:
            return false
        }
    }
}
