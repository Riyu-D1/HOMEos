import SwiftUI

/// Static startup surface. It deliberately uses text rather than an indefinite
/// spinner, matching the owner rule against continuous loading decoration.
struct StartupView: View {
    let startupError: String?

    var body: some View {
        ZStack {
            Theme.Wallpaper.linearGradient
                .ignoresSafeArea()
            VStack(spacing: Theme.Spacing.sectionSpacing) {
                Text("HOMEos")
                    .font(.largeTitle)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                if startupError != nil {
                    Text("HOMEos startup failed")
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                    Text("Technical detail is kept in Diagnostics rather than normal shell copy.")
                        .font(.callout)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Starting HOMEos…")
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
