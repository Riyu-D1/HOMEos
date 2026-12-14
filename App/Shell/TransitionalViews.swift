import SwiftUI
import HomeCore

// MARK: - Transitional Activity (F7 will replace this surface)

/// Truthful low-cost activity list over `HomeStore.recentActivity`. Timestamp
/// text is precomputed for the snapshot; rows do not own timers and the copy
/// never claims realtime delivery.
struct ActivityView: View {
    let rows: [ShellActivityRowPresentation]
    let emptyText: String
    let footerText: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                if rows.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                        Text("No activity")
                            .font(.title3.weight(.semibold))
                            .foregroundColor(Theme.Colors.textPrimary.color)
                            .accessibilityAddTraits(.isHeader)
                        Text(emptyText)
                            .font(.body)
                            .foregroundColor(Theme.Colors.textSecondary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Detail.outerPadding)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                            .fill(Theme.Colors.surface.color)
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("shell.activity.empty")
                } else {
                    LazyVStack(spacing: Theme.Spacing.tileSpacing) {
                        ForEach(rows) { row in
                            ActivityRowView(row: row)
                        }
                    }
                }

                Text(footerText)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
            .padding(.top, Theme.Spacing.horizontalScreenMargin)
            .padding(.bottom, ShellLayout.askBarReservedBottomInset + Theme.Spacing.sectionSpacing)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.Wallpaper.linearGradient.ignoresSafeArea())
        .navigationTitle("Activity")
        .accessibilityIdentifier("shell.activity")
    }
}

private struct ActivityRowView: View {
    let row: ShellActivityRowPresentation

    private var iconColor: Color {
        switch row.tone {
        case .neutral: return Theme.Colors.textSecondary.color
        case .success: return Theme.StateColors.success.color
        case .warning: return Theme.StateColors.warning.color
        case .critical: return Theme.StateColors.critical.color
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
            Image(systemName: row.symbolName)
                .symbolRenderingMode(.monochrome)
                .foregroundColor(iconColor)
                .frame(width: 24, alignment: .center)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.headerToContent) {
                    Text(row.kindTitle)
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Theme.Spacing.headerToContent)
                    Text(row.timestampText)
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                }
                Text(row.summary)
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
        .accessibilityIdentifier("shell.activity.row.\(row.eventID.uuidString)")
    }
}

// MARK: - Transitional Integrations (F6 will replace the auth/management UI)

/// Compact integration health list. Management deliberately routes to the
/// existing diagnostics surface rather than cloning the F6 authentication UI
/// or exposing destructive removal here.
struct IntegrationsView<DiagnosticsContent: View>: View {
    let rows: [IntegrationRowPresentation]
    let diagnosticsContent: DiagnosticsContent

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                if rows.allSatisfy({ !$0.isConfigured }) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                        Text("No integrations are set up.")
                            .font(.headline)
                            .foregroundColor(Theme.Colors.textPrimary.color)
                        Text("Open Diagnostics to sign in to an integration.")
                            .font(.body)
                            .foregroundColor(Theme.Colors.textSecondary.color)
                            .fixedSize(horizontal: false, vertical: true)
                        NavigationLink(destination: diagnosticsContent) {
                            Text("Open Diagnostics")
                        }
                        .buttonStyle(.shellSecondary)
                        .accessibilityIdentifier("shell.integrations.emptyDiagnostics")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Detail.outerPadding)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                            .fill(Theme.Colors.surface.color)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                            .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
                    )
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("shell.integrations.empty")
                }

                LazyVStack(spacing: Theme.Spacing.tileSpacing) {
                    ForEach(rows) { row in
                        NavigationLink(destination: diagnosticsContent) {
                            IntegrationRowContent(row: row)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("shell.integrations.row.\(row.kind.rawValue)")
                        .accessibilityHint("Opens Diagnostics for sign-in and advanced management")
                    }
                }

                Text("Integration sign-in, detailed health and destructive removal remain in Diagnostics/advanced UI. This transitional list reports health only and does not claim realtime state.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
            .padding(.top, Theme.Spacing.horizontalScreenMargin)
            .padding(.bottom, ShellLayout.askBarReservedBottomInset + Theme.Spacing.sectionSpacing)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.Wallpaper.linearGradient.ignoresSafeArea())
        .navigationTitle("Integrations")
        .accessibilityIdentifier("shell.integrations")
    }
}

private struct IntegrationRowContent: View {
    let row: IntegrationRowPresentation

    private var iconColor: Color {
        switch row.tone {
        case .neutral: return Theme.Colors.textSecondary.color
        case .success: return Theme.StateColors.success.color
        case .warning: return Theme.StateColors.warning.color
        case .critical: return Theme.StateColors.critical.color
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
            Image(systemName: row.symbolName)
                .symbolRenderingMode(.monochrome)
                .foregroundColor(iconColor)
                .frame(width: 24, alignment: .center)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.headerToContent) {
                    Text(row.title)
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Theme.Spacing.headerToContent)
                    Text(row.stateTitle)
                        .font(.callout)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                }
                Text(row.detailText)
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
}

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
                                Text("Integration sign-in, advanced device controls, runtime state and event log.")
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
            .padding(.bottom, ShellLayout.askBarReservedBottomInset + Theme.Spacing.sectionSpacing)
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
