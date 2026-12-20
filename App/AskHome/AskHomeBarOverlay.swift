import SwiftUI

extension View {
    /// Reserve the actual bar height, including wrapped input. The scroll
    /// viewport ends above the bar and the keyboard safe area moves both.
    func withAskHomeBar(
        coordinator: AskHomeCoordinator,
        onShowActivity: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: Theme.Spacing.baseGrid) {
            self
            AskHomeCommandBar(coordinator: coordinator, onShowActivity: onShowActivity)
                .layoutPriority(1)
        }
        .background(WallpaperBackground())
    }
}
