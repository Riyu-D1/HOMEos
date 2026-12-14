import SwiftUI

/// Static startup surface. It deliberately uses text rather than an indefinite
/// spinner, matching the owner rule against continuous loading decoration.
struct StartupView: View {
    var body: some View {
        ZStack {
            Theme.Wallpaper.linearGradient
                .ignoresSafeArea()
            VStack(spacing: Theme.Spacing.sectionSpacing) {
                Text("HOMEos")
                    .font(.largeTitle)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                Text("Starting HOMEos…")
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.Detail.outerPadding)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("shell.startup")
        }
    }
}
