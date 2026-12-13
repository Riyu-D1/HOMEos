import CoreGraphics

/// Layout contract for the floating Ask HOMEos bar.
///
/// The shell can either use `askHomeCommandBarOverlay` (which measures and
/// reserves the exact footprint) or read `AskHomeBarHeightPreferenceKey` and
/// pass the value to `reservedBottomInset`. The collapsed fallback is always
/// large enough for a 44 pt input target, vertical content padding and the
/// baseline bottom gap, so the bar never covers final-row tile copy or hit targets.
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

    /// Geometric overlap between a keyboard end frame and a container view in
    /// the same coordinate space. Off-screen, floating-away or zero rectangles
    /// produce zero; overlap is clamped to the container height.
    static func keyboardOverlap(frameEnd: CGRect, containerBounds: CGRect) -> CGFloat {
        guard !frameEnd.isNull, !frameEnd.isEmpty, !containerBounds.isEmpty else { return 0 }
        guard containerBounds.intersects(frameEnd) else { return 0 }
        let top = max(frameEnd.minY, containerBounds.minY)
        let overlap = containerBounds.maxY - top
        return min(containerBounds.height, max(0, overlap))
    }

    /// Bottom padding that keeps the bar clear of the keyboard using only
    /// iPadOS-15-safe keyboard frame notifications. The home-indicator safe
    /// area already occupies part of the raw keyboard overlap, so it is
    /// subtracted before adding the baseline visual gap.
    static func bottomPadding(keyboardOverlapHeight: CGFloat, bottomSafeAreaInset: CGFloat) -> CGFloat {
        baseBottomPadding + max(0, keyboardOverlapHeight - max(0, bottomSafeAreaInset))
    }

    /// Exact measured overlay footprint, with a conservative collapsed fallback
    /// before measurement arrives. The value already includes bottom padding.
    static func reservedBottomInset(measuredHeight: CGFloat) -> CGFloat {
        guard measuredHeight.isFinite, measuredHeight > 0 else {
            return fallbackReservedBottomInset
        }
        return max(fallbackReservedBottomInset, measuredHeight.rounded(.up))
    }
}
