import CoreGraphics

/// Layout contract for the floating Ask HOMEos bar.
///
/// The shell lays out the bar and dashboard as siblings. Fallback measurements
/// are for clients that need a conservative estimate before layout.
enum AskHomeBarMetrics {
    static let baseBottomPadding: CGFloat = Theme.Spacing.baseGrid
    static let contentPadding: CGFloat = Theme.Spacing.tileInternalPadding
    static let inputMinimumHeight: CGFloat = Theme.HitTarget.minimum
    /// Bounded prompt editor height. The editor wraps Dynamic Type and then
    /// vertically scrolls rather than allowing the floating panel to become
    /// unbounded over the dashboard.
    static let promptMaximumHeight: CGFloat = 128
    /// Component-specific vertical text inset needed to centre one line of the
    /// iPadOS 15 body font inside the 44 pt minimum target while preserving
    /// Dynamic Type growth. It is intentionally centralized rather than
    /// repeated in the UIKit/SwiftUI bridge layers.
    static let promptTextVerticalInset: CGFloat = 11
    /// Bounded exact-action/result list area. Backend proposals are capped at
    /// 10 actions; larger Dynamic Type scrolls inside this bounded region.
    static let actionListMaximumHeight: CGFloat = 240
    static let collapsedContentHeight: CGFloat = contentPadding * 2 + inputMinimumHeight
    /// Conservative first-frame fallback. Text metrics can round a one-line
    /// Dynamic Type editor slightly above the nominal 44 pt input target, so
    /// the fallback uses the next 8 pt grid step rather than risking even a
    /// transient overlap with final-row tile hit targets.
    static let fallbackReservedBottomInset: CGFloat = 80

    /// Exact measured overlay footprint, with a conservative collapsed fallback
    /// before measurement arrives. The value already includes bottom padding.
    static func reservedBottomInset(measuredHeight: CGFloat) -> CGFloat {
        guard measuredHeight.isFinite, measuredHeight > 0 else {
            return fallbackReservedBottomInset
        }
        return max(fallbackReservedBottomInset, measuredHeight.rounded(.up))
    }
}
