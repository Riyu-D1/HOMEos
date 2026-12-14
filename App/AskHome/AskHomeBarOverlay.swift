import SwiftUI

/// Publishes the total measured footprint of the floating Ask HOMEos bar,
/// including its normal baseline bottom padding. Keyboard avoidance itself is
/// supplied by the system keyboard safe area and is intentionally not included
/// in this measurement. A shell can consume this key directly or use the
/// overlay modifier below.
struct AskHomeBarHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat { AskHomeBarMetrics.fallbackReservedBottomInset }

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct AskHomeBarHeightMeasurement: ViewModifier {
    func body(content: Content) -> some View {
        content.background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: AskHomeBarHeightPreferenceKey.self,
                    value: proxy.size.height
                )
            }
        )
    }
}

extension View {
    /// Measures this bar's complete footprint after outer padding. The
    /// GeometryReader lives in a background, so it does not alter layout or
    /// add per-frame work beyond ordinary preference propagation.
    func measureAskHomeBarHeight() -> some View {
        modifier(AskHomeBarHeightMeasurement())
    }

    /// Reusable integration point for a later dashboard shell. It overlays the
    /// compact command bar and simultaneously reserves the exact measured
    /// bottom footprint so final-row tile hit targets and copy cannot be covered.
    /// This modifier is deliberately component-local: it does not create or
    /// wire a backend controller itself.
    func askHomeCommandBarOverlay(
        coordinator: AskHomeCoordinator,
        onShowActivity: (() -> Void)? = nil
    ) -> some View {
        modifier(AskHomeCommandBarOverlayModifier(
            coordinator: coordinator,
            onShowActivity: onShowActivity
        ))
    }
}

private struct AskHomeCommandBarOverlayModifier: ViewModifier {
    @ObservedObject var coordinator: AskHomeCoordinator
    var onShowActivity: (() -> Void)?
    @State private var measuredHeight = AskHomeBarMetrics.fallbackReservedBottomInset

    func body(content: Content) -> some View {
        // The measured height is intentionally only the compact rendered bar
        // plus its normal baseline gap. Keyboard avoidance is supplied by
        // SwiftUI's keyboard safe area, so this inset cannot enter a
        // keyboard-driven resize feedback loop.
        content
            .padding(.bottom, AskHomeBarMetrics.reservedBottomInset(measuredHeight: measuredHeight))
            .overlay(alignment: .bottom) {
                AskHomeCommandBar(
                    coordinator: coordinator,
                    onShowActivity: onShowActivity
                )
            }
            .onPreferenceChange(AskHomeBarHeightPreferenceKey.self) { height in
                measuredHeight = AskHomeBarMetrics.reservedBottomInset(measuredHeight: height)
            }
    }
}
