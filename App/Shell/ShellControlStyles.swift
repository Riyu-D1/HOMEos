import SwiftUI

/// Compact rectangular shell button treatment using the owner-mandated 12 pt
/// button radius and 44 pt minimum target. It deliberately avoids materials;
/// material use remains restricted to approved tile/sheet/bar surfaces.
struct ShellSecondaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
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

/// Filled primary action used sparingly in transitional detail surfaces. The
/// system accent keeps it recognisably operable while the shell avoids adding
/// a new owner colour token for this temporary control.
struct ShellPrimaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundColor(.white)
            .padding(.horizontal, Theme.Spacing.controlRow)
            .frame(minHeight: Theme.HitTarget.minimum)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(Color.accentColor.opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.45))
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

/// Press feedback for compact rectangular actions whose labels already carry
/// the owner-required 44 pt target, radius, fill and border. Keeping this
/// style feedback-only is deliberate: applying it cannot widen buttons or
/// otherwise change the layout of the Ask bar or Activity empty/error states.
/// The brief whole-control opacity shift remains visible on both material and
/// opaque surfaces, including under Reduce Motion where scale is removed.
struct ShellActionPressFeedbackButtonStyle: ButtonStyle {
    let prominent: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let activePress = configuration.isPressed && isEnabled
        return configuration.label
            .opacity(PressFeedbackOpacity.resolve(isPressed: activePress, prominent: prominent))
            .scaleEffect(PressFeedbackScale.resolve(isPressed: activePress, reduceMotion: reduceMotion))
            .animation(PressFeedbackTiming.resolve(reduceMotion: reduceMotion).animation, value: configuration.isPressed)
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
