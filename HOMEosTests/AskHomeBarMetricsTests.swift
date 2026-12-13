import Testing
import CoreGraphics
@testable import HOMEos

/// Pure layout-contract tests proving the floating command bar publishes a
/// conservative bottom inset and uses deterministic iPadOS-15-safe keyboard
/// geometry rather than covering final-row tile hit targets.
struct AskHomeBarMetricsTests {

    @Test func collapsedFallbackCoversMinimumHitTargetPaddingAndBottomGap() {
        #expect(AskHomeBarMetrics.inputMinimumHeight == Theme.HitTarget.minimum)
        #expect(AskHomeBarMetrics.inputMinimumHeight >= 44)
        #expect(AskHomeBarMetrics.collapsedContentHeight == 68)
        // The first-frame fallback is deliberately conservative because text
        // metrics can round above the nominal input height.
        #expect(AskHomeBarMetrics.fallbackReservedBottomInset == 80)
        #expect(AskHomeBarMetrics.fallbackReservedBottomInset > AskHomeBarMetrics.collapsedContentHeight + AskHomeBarMetrics.baseBottomPadding)
        #expect(Int(AskHomeBarMetrics.fallbackReservedBottomInset) % 8 == 0)
    }

    @Test func promptAndActionAreasAreBoundedForA8() {
        #expect(AskHomeBarMetrics.promptMaximumHeight == 128)
        #expect(AskHomeBarMetrics.promptTextVerticalInset == 11)
        #expect(AskHomeBarMetrics.actionListMaximumHeight == 240)
        #expect(Int(AskHomeBarMetrics.promptMaximumHeight) % 8 == 0)
        #expect(Int(AskHomeBarMetrics.actionListMaximumHeight) % 8 == 0)
    }

    @Test func measuredInsetNeverDropsBelowFallback() {
        #expect(AskHomeBarMetrics.reservedBottomInset(measuredHeight: 0) == 80)
        #expect(AskHomeBarMetrics.reservedBottomInset(measuredHeight: -10) == 80)
        #expect(AskHomeBarMetrics.reservedBottomInset(measuredHeight: 44) == 80)
        #expect(AskHomeBarMetrics.reservedBottomInset(measuredHeight: 80.1) == 81)
        #expect(AskHomeBarMetrics.reservedBottomInset(measuredHeight: 240.2) == 241)
    }

    @Test func keyboardOverlapUsesPureIntersectionGeometry() {
        let container = CGRect(x: 0, y: 0, width: 768, height: 1024)
        #expect(AskHomeBarMetrics.keyboardOverlap(
            frameEnd: CGRect(x: 0, y: 700, width: 768, height: 324),
            containerBounds: container
        ) == 324)
        #expect(AskHomeBarMetrics.keyboardOverlap(
            frameEnd: CGRect(x: 0, y: 1_100, width: 768, height: 324),
            containerBounds: container
        ) == 0)
        #expect(AskHomeBarMetrics.keyboardOverlap(
            frameEnd: CGRect(x: 0, y: -100, width: 768, height: 2_000),
            containerBounds: container
        ) == 1_024)
        #expect(AskHomeBarMetrics.keyboardOverlap(frameEnd: .zero, containerBounds: container) == 0)
    }

    @Test func keyboardBottomPaddingSubtractsBottomSafeAreaAndKeepsBaselineGap() {
        #expect(AskHomeBarMetrics.bottomPadding(keyboardOverlapHeight: 0, bottomSafeAreaInset: 20) == 8)
        #expect(AskHomeBarMetrics.bottomPadding(keyboardOverlapHeight: 100, bottomSafeAreaInset: 20) == 88)
        #expect(AskHomeBarMetrics.bottomPadding(keyboardOverlapHeight: 100, bottomSafeAreaInset: 0) == 108)
        // If overlap is entirely inside the home-indicator area, only the
        // baseline visual gap remains; the keyboard is not covering content.
        #expect(AskHomeBarMetrics.bottomPadding(keyboardOverlapHeight: 10, bottomSafeAreaInset: 20) == 8)
    }
}
