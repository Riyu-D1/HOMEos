import Testing
@testable import HOMEos

/// Pins the exact owner-mandated press feedback: 0.2 s easeOut tint/opacity
/// plus 0.98 scale on touch-down, with Reduce Motion removing scale and
/// capping remaining fades at 100 ms (design-system.md section 10).
struct PressFeedbackTests {

    @Test func exactPressConstants() {
        #expect(Theme.Motion.pressDuration == 0.2)
        #expect(Theme.Motion.pressScale == 0.98)
        #expect(Theme.Motion.reducedMotionMaximumFadeDuration == 0.1)
    }

    @Test func normalPressTimingIsExactEaseOut() {
        let timing = PressFeedbackTiming.resolve(reduceMotion: false)
        #expect(timing == .easeOut(duration: 0.2))
        #expect(timing.duration == 0.2)
    }

    @Test func reduceMotionTimingIsCappedLinearFade() {
        let timing = PressFeedbackTiming.resolve(reduceMotion: true)
        #expect(timing == .linear(duration: 0.1))
        // Never exceeds the 100 ms reduced-motion fade cap.
        #expect(timing.duration <= 0.1)
    }

    @Test func pressScaleAppliesExactlyOnTouchDown() {
        #expect(PressFeedbackScale.resolve(isPressed: true, reduceMotion: false) == 0.98)
        #expect(PressFeedbackScale.resolve(isPressed: false, reduceMotion: false) == 1)
    }

    @Test func reduceMotionRemovesScaleAndDisplacement() {
        // Scale is removed entirely under Reduce Motion, pressed or not.
        #expect(PressFeedbackScale.resolve(isPressed: true, reduceMotion: true) == 1)
        #expect(PressFeedbackScale.resolve(isPressed: false, reduceMotion: true) == 1)
    }

    @Test func compactActionOpacityMatchesEstablishedPressedFeedback() {
        #expect(PressFeedbackOpacity.resolve(isPressed: true, prominent: true) == 0.78)
        #expect(PressFeedbackOpacity.resolve(isPressed: true, prominent: false) == 0.72)
        #expect(PressFeedbackOpacity.resolve(isPressed: false, prominent: true) == 1)
        #expect(PressFeedbackOpacity.resolve(isPressed: false, prominent: false) == 1)
    }

    @Test func scaleIsNeverATransformativeDisplacement() {
        // The press scale is subtle feedback, not large-scale movement: it
        // stays within 2% of identity in every combination.
        for isPressed in [true, false] {
            for reduceMotion in [true, false] {
                let scale = PressFeedbackScale.resolve(isPressed: isPressed, reduceMotion: reduceMotion)
                #expect(scale >= 0.98)
                #expect(scale <= 1)
            }
        }
    }
}
