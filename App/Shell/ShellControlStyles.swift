import SwiftUI

/// Compact rectangular shell button treatment using the owner-mandated 12 pt
/// button radius and 44 pt minimum target. It deliberately avoids materials;
/// material use remains restricted to approved tile/sheet/bar surfaces.
struct ShellSecondaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundColor(Theme.Colors.textPrimary.color)
            .padding(.horizontal, Theme.Spacing.controlRow)
            .frame(minHeight: Theme.HitTarget.minimum)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(configuration.isPressed ? Theme.Colors.tileOffPressedFallback.color : Theme.Colors.tileOffFallback.color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .strokeBorder(Theme.Colors.tileOffBorder.color, lineWidth: Theme.Border.hairlineWidth)
            )
            .scaleEffect(PressFeedbackScale.resolve(isPressed: configuration.isPressed, reduceMotion: reduceMotion))
            .animation(PressFeedbackTiming.resolve(reduceMotion: reduceMotion).animation, value: configuration.isPressed)
    }
}

/// Invert the surface and text pair for strong contrast in both appearances.
struct ShellPrimaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundColor(Theme.Colors.surface.color)
            .padding(.horizontal, Theme.Spacing.controlRow)
            .frame(minHeight: Theme.HitTarget.minimum)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(Theme.Colors.textPrimary.color.opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.45))
            )
            .scaleEffect(PressFeedbackScale.resolve(isPressed: configuration.isPressed && isEnabled, reduceMotion: reduceMotion))
            .animation(PressFeedbackTiming.resolve(reduceMotion: reduceMotion).animation, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == ShellSecondaryButtonStyle {
    static var shellSecondary: ShellSecondaryButtonStyle { ShellSecondaryButtonStyle() }
}

extension ButtonStyle where Self == ShellPrimaryButtonStyle {
    static var shellPrimary: ShellPrimaryButtonStyle { ShellPrimaryButtonStyle() }
}

/// Compact rectangular action treatment shared by Ask and Activity buttons.
/// Button labels own their text, padding and exact 44 pt target; this style
/// owns the common radius, fill and border so pressed feedback changes the
/// fill without dimming the accessible label text. It uses the same bounded
/// 0.98 touch-down scale policy as the rest of the shell, with scale removed
/// under Reduce Motion.
struct ShellActionPressFeedbackButtonStyle: ButtonStyle {
    let prominent: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let activePress = configuration.isPressed && isEnabled
        return configuration.label
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(fillColor(isPressed: activePress))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .stroke(
                        prominent ? Color.clear : Theme.Colors.textSecondary.color,
                        lineWidth: Theme.Border.hairlineWidth
                    )
            )
            .scaleEffect(PressFeedbackScale.resolve(isPressed: activePress, reduceMotion: reduceMotion))
            .animation(PressFeedbackTiming.resolve(reduceMotion: reduceMotion).animation, value: configuration.isPressed)
    }

    private func fillColor(isPressed: Bool) -> Color {
        if prominent {
            return Theme.Colors.textPrimary.color.opacity(isPressed ? 0.78 : 1)
        }
        return isPressed ? Theme.Colors.tileOffPressedFallback.color : Color.clear
    }
}

extension ButtonStyle where Self == ShellActionPressFeedbackButtonStyle {
    static func shellActionFeedback(prominent: Bool) -> ShellActionPressFeedbackButtonStyle {
        ShellActionPressFeedbackButtonStyle(prominent: prominent)
    }
}

/// Small borderless affordance style for the tile's detail target. It keeps
/// the same touch-down timing/scale policy as the tile body while adding only
/// a restrained opacity cue; no material or extra target chrome is invented.
struct ShellDetailAffordanceButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(PressFeedbackScale.resolve(isPressed: configuration.isPressed, reduceMotion: reduceMotion))
            .animation(PressFeedbackTiming.resolve(reduceMotion: reduceMotion).animation, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == ShellDetailAffordanceButtonStyle {
    static var shellDetailAffordance: ShellDetailAffordanceButtonStyle { ShellDetailAffordanceButtonStyle() }
}
