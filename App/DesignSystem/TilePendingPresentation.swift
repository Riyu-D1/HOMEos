import SwiftUI

/// Pure copy and accessibility model for command-pending tiles, implementing
/// the owner rules in `docs/design/design-system.md` section 6:
///
/// - pending copy is concise, sentence case and uses the typographic ellipsis
///   ("Turning on…" / "Turning off…");
/// - while a command is pending the accessible state/value must say pending
///   and must not describe the optimistic requested end state as confirmed;
/// - the pending treatment never presents the requested state as confirmed
///   success, in copy or in accessibility.
///
/// The model is pure and fully testable without rendering. The visual state
/// precedence itself (neutral treatment for unavailable/unreachable/stale,
/// requested end-state treatment for pending) lives in `TileFillPolicy`.
enum TilePendingPresentation {

    /// Resolved pending presentation for one tile visual state.
    struct Resolution: Equatable, Sendable {
        /// True only for command-pending states. Confirmed states never show
        /// the indicator.
        var showsPendingIndicator: Bool
        /// Visible concise pending copy ("Turning on…"), nil when confirmed.
        var pendingLabel: String?
        /// Accessibility value fragment for the pending control, explicitly
        /// unconfirmed. Nil when the state is confirmed, because confirmed
        /// copy is the product layer's own honest state text.
        var accessibilityValue: String?
        /// The requested end state while pending; nil when confirmed.
        var requestedActive: Bool?
    }

    /// Concise visible pending copy for a power command. Uses the typographic
    /// ellipsis (U+2026), not three ASCII dots.
    static func pendingPowerLabel(turningOn: Bool) -> String {
        turningOn ? "Turning on…" : "Turning off…"
    }

    /// Accessibility value while a power command is in flight. The wording is
    /// deliberately progressive and explicitly unconfirmed: it never reads as
    /// the end state ("On"/"Off") having been reached.
    static func pendingAccessibilityValue(turningOn: Bool) -> String {
        turningOn
            ? "Turning on, not yet confirmed"
            : "Turning off, not yet confirmed"
    }

    /// Resolves the pending presentation for a tile visual state. Confirmed
    /// states produce an empty resolution: no indicator, no pending copy, no
    /// pending accessibility value.
    static func resolve(_ state: TileVisualState) -> Resolution {
        switch state {
        case .off, .on:
            return Resolution(
                showsPendingIndicator: false,
                pendingLabel: nil,
                accessibilityValue: nil,
                requestedActive: nil
            )
        case .pending(let requestedActive):
            return Resolution(
                showsPendingIndicator: true,
                pendingLabel: pendingPowerLabel(turningOn: requestedActive),
                accessibilityValue: pendingAccessibilityValue(turningOn: requestedActive),
                requestedActive: requestedActive
            )
        }
    }
}

/// The static in-flight ring badge required by the owner for pending tiles.
///
/// This is deliberately *not* a spinning `ProgressView` and carries no arc
/// fraction: section 12 forbids continuous decorative animation, and a static
/// full ring cannot imply fractional progress the system does not know. The
/// in-flight meaning is carried by the adjacent pending copy and the
/// control's accessibility value. The ring therefore performs no animation
/// under any environment, including full-motion settings.
struct TilePendingRing: View {
    /// Color of the ring stroke; callers pass the tile's resolved secondary
    /// text color for the *requested* end state so the badge sits in the same
    /// emphasis family as the pending copy.
    var foreground: SRGBColor

    var body: some View {
        Circle()
            .strokeBorder(
                foreground.color,
                lineWidth: Theme.PendingIndicator.ringLineWidth
            )
            .frame(
                width: Theme.PendingIndicator.ringDiameter,
                height: Theme.PendingIndicator.ringDiameter
            )
    }
}

/// Reusable composed pending cue: the static ring badge plus the concise
/// pending label, laid out as a unit tiles can place wherever their layout
/// puts the state line or badge area.
///
/// The overlay is a visual cue only and hides itself from accessibility:
/// duplicating its label in the accessibility tree would read the pending
/// state twice. The host control must instead expose
/// `TilePendingPresentation.pendingAccessibilityValue(turningOn:)` as part of
/// its own accessibility value while pending, so the in-flight state is
/// announced exactly once, as a property of the control the user activated.
struct TilePendingOverlay: View {
    /// The requested end state: true while turning on, false while turning off.
    var turningOn: Bool
    /// Foreground color for ring and label — normally the tile's resolved
    /// `secondaryText` for the requested end state.
    var foreground: SRGBColor

    var body: some View {
        HStack(spacing: Theme.PendingIndicator.ringToLabelSpacing) {
            TilePendingRing(foreground: foreground)
            Text(TilePendingPresentation.pendingPowerLabel(turningOn: turningOn))
                .font(.callout)
                .foregroundColor(foreground.color)
        }
        .accessibilityHidden(true)
    }
}
