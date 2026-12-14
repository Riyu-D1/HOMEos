import SwiftUI

/// Pure, testable description of the owner-mandated press-feedback timing.
///
/// Exact owner values (design-system.md section 10): feedback starts on
/// touch-down, uses `.easeOut(duration: 0.2)` and restores on release. Under
/// Reduce Motion, scale/displacement is removed and remaining opacity/color
/// fades are capped at 100 ms.
enum PressFeedbackTiming: Equatable, Sendable {
    case easeOut(duration: Double)
    case linear(duration: Double)

    /// Resolves the press animation timing for the current Reduce Motion
    /// setting. Normal interaction uses the exact 0.2 s easeOut curve; Reduce
    /// Motion permits at most a 100 ms linear fade.
    static func resolve(reduceMotion: Bool) -> PressFeedbackTiming {
        if reduceMotion {
            return .linear(duration: Theme.Motion.reducedMotionMaximumFadeDuration)
        }
        return .easeOut(duration: Theme.Motion.pressDuration)
    }

    var duration: Double {
        switch self {
        case .easeOut(let duration), .linear(let duration):
            return duration
        }
    }

    /// The SwiftUI animation for this timing.
    var animation: Animation {
        switch self {
        case .easeOut(let duration):
            return .easeOut(duration: duration)
        case .linear(let duration):
            return .linear(duration: duration)
        }
    }
}

/// Pure press-scale policy: the exact 0.98 scale on touch-down, removed
/// entirely under Reduce Motion.
enum PressFeedbackScale {
    static func resolve(isPressed: Bool, reduceMotion: Bool) -> CGFloat {
        guard isPressed, !reduceMotion else { return 1 }
        return Theme.Motion.pressScale
    }
}

/// Pure opacity policy for compact rectangular actions whose labels own their
/// layout and fill. The values mirror the established settings-action pressed
/// fills: prominent actions dim slightly less than border/secondary actions.
enum PressFeedbackOpacity {
    static func resolve(isPressed: Bool, prominent: Bool) -> Double {
        guard isPressed else { return 1 }
        return prominent ? 0.78 : 0.72
    }
}

/// Reusable press button style for device tiles implementing the exact
/// owner-mandated press feedback:
///
/// - feedback starts on touch-down: the tint/fill change (the tile background
///   resolves to its pressed treatment) plus `scaleEffect(0.98)`;
/// - both animate with `.easeOut(duration: 0.2)` and restore on release;
/// - under Reduce Motion the scale/displacement is removed entirely and the
///   remaining tint/opacity fade is capped at 100 ms.
///
/// The style owns the tile background so the pressed fill swap and the scale
/// share one animation transaction; tile content (device name, state text)
/// is deliberately not dimmed — pressed tiles leave text unchanged.
///
/// The animation durations are never used for continuous or looping motion;
/// they only cover the touch-down/touch-up transition, consistent with the
/// owner rule of no continuous animation.
struct TilePressButtonStyle: ButtonStyle {
    /// The tile's visual state when not pressed. Pending states keep their
    /// unconfirmed cue while pressed.
    let state: TileVisualState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .tileBackground(state: state, isPressed: configuration.isPressed)
            .scaleEffect(
                PressFeedbackScale.resolve(
                    isPressed: configuration.isPressed,
                    reduceMotion: reduceMotion
                )
            )
            .animation(
                PressFeedbackTiming.resolve(reduceMotion: reduceMotion).animation,
                value: configuration.isPressed
            )
    }
}

extension ButtonStyle where Self == TilePressButtonStyle {
    /// The owner-mandated tile press feedback style for the given tile state.
    static func homeosTile(state: TileVisualState) -> TilePressButtonStyle {
        TilePressButtonStyle(state: state)
    }
}
