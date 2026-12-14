import SwiftUI
import HomeCore

/// Reusable settings-style integration detail. Sign-out and destructive
/// removal actions exist only in this detail/settings surface; reusable room
/// tiles must never embed these callbacks.
struct IntegrationDetailView: View {
    let state: IntegrationDetailViewState
    /// Pass only an awaiting confirmation. During `.confirming`, the parent
    /// removes this value so the system alert closes without racing the
    /// reducer's explicit cancellation event.
    let removalConfirmation: IntegrationRemovalConfirmation?
    let onRefresh: () -> Void
    let onSignIn: () -> Void
    let onSignOut: () -> Void
    let onRequestRemoval: () -> Void
    let onConfirmRemoval: () -> Void
    let onCancelRemoval: () -> Void
    /// Optional so an unembedded reusable detail never shows a dead
    /// diagnostics control. The shell supplies this when it can genuinely
    /// present the existing diagnostics surface.
    let onOpenDiagnostics: (() -> Void)?

    init(
        state: IntegrationDetailViewState,
        removalConfirmation: IntegrationRemovalConfirmation? = nil,
        onRefresh: @escaping () -> Void = {},
        onSignIn: @escaping () -> Void = {},
        onSignOut: @escaping () -> Void = {},
        onRequestRemoval: @escaping () -> Void = {},
        onConfirmRemoval: @escaping () -> Void = {},
        onCancelRemoval: @escaping () -> Void = {},
        onOpenDiagnostics: (() -> Void)? = nil
    ) {
        self.state = state
        self.removalConfirmation = removalConfirmation
        self.onRefresh = onRefresh
        self.onSignIn = onSignIn
        self.onSignOut = onSignOut
        self.onRequestRemoval = onRequestRemoval
        self.onConfirmRemoval = onConfirmRemoval
        self.onCancelRemoval = onCancelRemoval
        self.onOpenDiagnostics = onOpenDiagnostics
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                header
                healthSection
                authenticationSection
                actionsSection
                advancedSection
            }
            .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
            .padding(.vertical, Theme.Spacing.horizontalScreenMargin)
        }
        .background(Theme.Wallpaper.linearGradient.ignoresSafeArea())
        .accessibilityIdentifier("integrations.detail.\(state.id.rawValue)")
        .alert(isPresented: removalAlertIsPresented) {
            Alert(
                title: Text(removalConfirmation?.title ?? "Remove integration?"),
                message: Text(removalConfirmation?.message ?? "This cannot be undone."),
                primaryButton: .destructive(
                    Text(removalConfirmation?.confirmTitle ?? "Remove"),
                    action: onConfirmRemoval
                ),
                secondaryButton: .cancel(
                    Text("Cancel"),
                    action: onCancelRemoval
                )
            )
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
            Image(systemName: SymbolCatalog.status.settings.activeName)
                .font(.system(size: Theme.Detail.symbolSize))
                .foregroundColor(Theme.Colors.textSecondary.color)
                .frame(minWidth: Theme.HitTarget.minimum, minHeight: Theme.HitTarget.minimum)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.displayName)
                    .font(.title2)
                    .fontWeight(.semibold)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Integration settings")
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var healthSection: some View {
        IntegrationDetailSection(title: "Status") {
            IntegrationHealthStatusLabel(
                presentation: state.health,
                symbolSize: Theme.Detail.symbolSize
            )
        }
    }

    private var authenticationSection: some View {
        IntegrationDetailSection(title: "Authentication") {
            if let authenticationStatus = state.authenticationStatus {
                Text(authenticationStatus)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No interactive sign-in is currently running. Authentication state is separate from the adapter status above.")
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if state.actionAvailability.canSignIn {
                Button(state.health.actionTitle ?? "Sign in") {
                    onSignIn()
                }
                .buttonStyle(.integrationAction(.primary))
                .accessibilityLabel(state.health.actionTitle ?? "Sign in to \(state.displayName)")
                .accessibilityIdentifier("integrations.detail.signIn.\(state.id.rawValue)")
            }
        }
    }

    private var actionsSection: some View {
        IntegrationDetailSection(title: "Refresh") {
            if state.isRefreshing {
                Button("Refreshing \(state.displayName)…") {}
                    .buttonStyle(.integrationAction(.secondary))
                    .disabled(true)
                    .accessibilityLabel("Refreshing \(state.displayName)")
            } else {
                Button("Refresh \(state.displayName)") {
                    onRefresh()
                }
                .buttonStyle(.integrationAction(state.actionAvailability.canSignIn ? .secondary : .primary))
                .disabled(!state.actionAvailability.canRefresh)
                .accessibilityIdentifier("integrations.detail.refresh.\(state.id.rawValue)")
            }

            if let reason = state.actionAvailability.refreshDisabledReason, !state.isRefreshing {
                Text(reason)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Checks the integration now. A completed check does not prove every device is online.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var advancedSection: some View {
        IntegrationDetailSection(title: "Advanced") {
            Text("Advanced actions can change credentials or local integration data. Sign-out removes stored credentials but keeps cached devices; removal always requires confirmation.")
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)

            if state.isSigningOut {
                Text("Signing out of \(state.displayName)…")
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textPrimary.color)
            }
            if state.isRemoving {
                Text("Removing \(state.displayName)…")
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textPrimary.color)
            }

            AdvancedActionsMenu(
                state: state,
                onSignOut: onSignOut,
                onRequestRemoval: onRequestRemoval,
                onOpenDiagnostics: onOpenDiagnostics
            )
            if !hasAvailableAdvancedAction {
                Text("Advanced actions are unavailable while sign-in or another integration operation is running.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The setter is intentionally inert: both real dismissal paths update the
    /// parent-owned confirmation state explicitly. This prevents Alert's
    /// automatic boolean write from being mistaken for the user's Cancel
    /// choice before the destructive action runs.
    private var removalAlertIsPresented: Binding<Bool> {
        Binding(
            get: { removalConfirmation != nil },
            set: { _ in }
        )
    }

    private var hasAvailableAdvancedAction: Bool {
        state.actionAvailability.canSignOut || (state.showsDiagnosticsAction && onOpenDiagnostics != nil) || state.actionAvailability.canRemove
    }
}

private struct IntegrationDetailSection<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text(title)
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.horizontalScreenMargin)
            .integrationPanel()
        }
    }
}

private struct AdvancedActionsMenu: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increaseContrast: Bool {
        IntegrationContrastAccessibility.isIncreased(colorSchemeContrast)
    }

    let state: IntegrationDetailViewState
    let onSignOut: () -> Void
    let onRequestRemoval: () -> Void
    let onOpenDiagnostics: (() -> Void)?

    var body: some View {
        Menu {
            if state.actionAvailability.canSignOut {
                Button("Sign out") {
                    onSignOut()
                }
            }
            if state.showsDiagnosticsAction, let onOpenDiagnostics {
                Button("Open diagnostics") {
                    onOpenDiagnostics()
                }
            }
            if state.actionAvailability.canRemove {
                Button(role: .destructive) {
                    onRequestRemoval()
                } label: {
                    Text("Remove \(state.displayName)")
                }
            }
        } label: {
            Label("Advanced actions", systemImage: SymbolCatalog.status.moreMenu.activeName)
                .font(.headline)
                .padding(.horizontal, 16)
                .frame(minHeight: Theme.HitTarget.minimum)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        .fill(Theme.Colors.surface.color)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        .stroke(
                            increaseContrast ? Theme.Colors.textPrimary.color : Theme.Colors.separator.color,
                            lineWidth: increaseContrast ? Theme.Border.increaseContrastWidth : Theme.Border.hairlineWidth
                        )
                )
        }
        .disabled(!hasAnyAction)
        .accessibilityLabel("Advanced actions for \(state.displayName)")
        .accessibilityHint("Shows sign-out, diagnostics and removal actions when available")
        .accessibilityIdentifier("integrations.detail.advanced.\(state.id.rawValue)")
    }

    private var hasAnyAction: Bool {
        state.actionAvailability.canSignOut || (state.showsDiagnosticsAction && onOpenDiagnostics != nil) || state.actionAvailability.canRemove
    }
}
