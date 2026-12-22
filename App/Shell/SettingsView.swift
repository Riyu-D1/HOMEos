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
    let aiProviderSettingsContent: AnyView?
    let diagnosticsContent: DiagnosticsContent

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                settingsSection(title: "Wallpaper") {
                    WallpaperPicker()
                }

                settingsSection(title: "This iPad") {
                    SettingsTextRow(
                        title: "Favourites",
                        detail: "Favourites are stored only in this app on this iPad. They do not sync to other devices."
                    )
                    if isSampleMode {
                        SettingsTextRow(
                            title: "Sample UI mode",
                            detail: "Devices are read-only samples. Diagnostics shows the actual app status."
                        )
                    }
                }

                if let aiProviderSettingsContent {
                    settingsSection(title: "Ask HOMEos") {
                        SettingsNavigationRow(
                            title: "AI provider",
                            detail: "Choose which AI service Ask HOMEos may use to plan device commands. API keys are stored in Keychain and are never shown.",
                            systemImage: "sparkles",
                            destination: aiProviderSettingsContent
                        )
                        .accessibilityIdentifier("settings.aiProvider")
                    }
                } else if isSampleMode {
                    settingsSection(title: "Ask HOMEos") {
                        SettingsTextRow(
                            title: "AI provider",
                            detail: "AI provider settings are unavailable in sample UI mode."
                        )
                        .accessibilityIdentifier("settings.aiProvider.sampleNotice")
                    }
                }

                settingsSection(title: "System status") {
                    if startupError != nil {
                        SettingsTextRow(
                            title: "Startup failed",
                            detail: "Open Diagnostics for startup details."
                        )
                    } else if startupMessage != nil {
                        SettingsTextRow(
                            title: "Startup complete",
                            detail: "HOMEos started. Integration health is reported per integration."
                        )
                    } else {
                        SettingsTextRow(
                            title: "Starting",
                            detail: "Preparing your home…"
                        )
                    }
                }

                settingsSection(title: "Advanced") {
                    SettingsNavigationRow(
                        title: "Diagnostics",
                        detail: "Advanced runtime state, event log and low-level integration diagnostics.",
                        systemImage: SymbolCatalog.status.information.activeName,
                        destination: diagnosticsContent
                    )
                    .accessibilityIdentifier("settings.diagnostics")
                }
            }
            .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
            .padding(.top, Theme.Spacing.horizontalScreenMargin)
            .padding(.bottom, Theme.Spacing.sectionSpacing)
            .background(ImmediateScrollTouches())
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.bottom, Theme.Spacing.controlRow)
        .background(WallpaperBackground())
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

private struct SettingsNavigationRow<Destination: View>: View {
    let title: String
    let detail: String
    let systemImage: String
    let destination: Destination

    var body: some View {
        NavigationLink(destination: destination) {
            HStack(spacing: Theme.Spacing.controlRow) {
                Image(systemName: systemImage)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                    Text(detail)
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
            .frame(maxWidth: .infinity, minHeight: Theme.HitTarget.minimum, alignment: .leading)
            .contentShape(Rectangle())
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

/// Built-in wallpaper choice, shown as swatches like Apple Home's wallpaper
/// picker. Each swatch previews the light or dark variant that is active.
private struct WallpaperPicker: View {
    @AppStorage(Theme.Wallpaper.Option.defaultsKey) private var selection = Theme.Wallpaper.Option.daylight.rawValue

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: Theme.Spacing.tileSpacing)], alignment: .leading, spacing: Theme.Spacing.tileSpacing) {
            ForEach(Theme.Wallpaper.Option.allCases) { option in
                let isSelected = option.rawValue == selection
                Button {
                    selection = option.rawValue
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        option.artwork
                            .frame(height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                    .stroke(isSelected ? Theme.Colors.textPrimary.color : Theme.Colors.separator.color, lineWidth: isSelected ? 3 : 1)
                            )
                            .overlay(alignment: .topTrailing) {
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.body)
                                        .foregroundColor(Theme.Colors.textPrimary.color)
                                        .padding(8)
                                        .accessibilityHidden(true)
                                }
                            }
                        Text(option.title)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundColor(Theme.Colors.textPrimary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(option.title) wallpaper")
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("settings.wallpaper.\(option.rawValue)")
            }
        }
        .animation(.easeOut(duration: 0.2), value: selection)
    }
}
