import SwiftUI

/// Shell placement for the reusable durable-activity timeline. The immutable
/// model is mapped by `ShellPresentationFactory` when a HomeStore snapshot is
/// invalidated; this adapter only supplies navigation and explicit refresh.
struct ShellActivityView: View {
    let model: ActivityTimelineModel
    let retryAction: (() -> Void)?
    let addIntegrationAction: () -> Void

    var body: some View {
        ActivityTimelineView(
            model: model,
            retryAction: retryAction,
            addIntegrationAction: addIntegrationAction
        )
        .background(Theme.Wallpaper.linearGradient.ignoresSafeArea())
        .navigationTitle("Activity")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shell.activity")
    }
}
