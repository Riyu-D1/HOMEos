import SwiftUI
import HomeAppCore
import HomeCore

// MARK: - Settings

/// Small truthful settings surface. Diagnostics stays visible and fully
/// functional behind this explicit advanced destination.
struct SettingsView<DiagnosticsContent: View>: View {
    let startupMessage: String?
    let startupError: String?
    let isSampleMode: Bool
    let diagnosticsContent: DiagnosticsContent

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                settingsSection(title: "This iPad") {
                    SettingsTextRow(
                        title: "Favourites",
                        detail: "Favourites are stored only in this app on this iPad. They do not sync to other devices."
                    )
                    if isSampleMode {
                        SettingsTextRow(
                            title: "Sample UI mode",
                            detail: "The dashboard is showing deterministic read-only sample values for UI validation. Diagnostics still uses the real HOMEos runtime."
                        )
                    }
                }

                settingsSection(title: "System status") {
                    if startupError != nil {
                        SettingsTextRow(
                            title: "Startup failed",
                            detail: "HOMEos could not start. Diagnostics contains technical detail when it is available; raw errors are not echoed here."
                        )
                    } else if startupMessage != nil {
                        SettingsTextRow(
                            title: "Startup complete",
                            detail: "HOMEos started. Integration health is reported per integration."
                        )
                    } else {
                        SettingsTextRow(
                            title: "Starting",
                            detail: "HOMEos is starting. No realtime availability is implied."
                        )
                    }
                }

                settingsSection(title: "Advanced") {
                    NavigationLink(destination: diagnosticsContent) {
                        HStack(spacing: Theme.Spacing.controlRow) {
                            Image(systemName: SymbolCatalog.status.information.activeName)
                                .foregroundColor(Theme.Colors.textSecondary.color)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Diagnostics")
                                    .font(.headline)
                                    .foregroundColor(Theme.Colors.textPrimary.color)
                                Text("Advanced runtime state, event log and low-level integration diagnostics.")
                                    .font(.callout)
                                    .foregroundColor(Theme.Colors.textSecondary.color)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: Theme.Spacing.controlRow)
                            Image(systemName: "chevron.right")
                                .font(.footnote)
                                .foregroundColor(Theme.Colors.textSecondary.color)
                                .accessibilityHidden(true)
                        }
                        .padding(Theme.Spacing.tileInternalPadding)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                                .fill(Theme.Colors.surface.color)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                                .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.diagnostics")
                }
            }
            .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
            .padding(.top, Theme.Spacing.horizontalScreenMargin)
            .padding(.bottom, Theme.Spacing.sectionSpacing)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.Wallpaper.linearGradient.ignoresSafeArea())
        .navigationTitle("Settings")
        .accessibilityIdentifier("shell.settings")
    }

    @ViewBuilder
    private func settingsSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Theme.Spacing.tileSpacing) {
                content()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SettingsTextRow: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
                .foregroundColor(Theme.Colors.textPrimary.color)
            Text(detail)
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Spacing.tileInternalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .fill(Theme.Colors.surface.color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
        )
        .accessibilityElement(children: .combine)
    }
}
