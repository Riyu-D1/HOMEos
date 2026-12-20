import SwiftUI

/// Static startup surface. It deliberately uses text rather than an indefinite
/// spinner, matching the owner rule against continuous loading decoration.
struct StartupView: View {
    let startupError: String?

    var body: some View {
        ZStack {
            WallpaperBackground()
            VStack(spacing: Theme.Spacing.controlRow) {
                Image(systemName: startupError == nil ? "house.fill" : "exclamationmark.triangle.fill")
                    .font(.largeTitle)
                    .foregroundColor(Theme.StateColors.warning.color)
                    .accessibilityHidden(true)
                Text("HOMEos")
                    .font(.largeTitle)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                if startupError != nil {
                    Text("HOMEos startup failed")
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                    Text("Try opening HOMEos again. Check Diagnostics if the problem continues.")
                        .font(.callout)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Preparing your home…")
                        .font(.callout)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Theme.Detail.outerPadding)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("shell.startup")
        }
    }
}
