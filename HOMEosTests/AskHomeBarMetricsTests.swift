import Testing
@testable import HOMEos

/// Pure layout-contract tests proving the floating command bar publishes a
/// conservative bottom inset rather than covering final-row tile hit targets.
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
}
