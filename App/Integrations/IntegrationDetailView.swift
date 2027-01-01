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
    let onAddTapoHost: ((String) -> Void)?
    let onRemoveTapoHost: ((String) -> Void)?
    @State private var manualIP = ""
    let onSignIn: () -> Void
    let onSignOut: () -> Void
    let onRequestRemoval: () -> Void
    let onConfirmRemoval: () -> Void
    let onCancelRemoval: () -> Void
    /// Optional so an unembedded reusable detail never shows a dead
    /// diagnostics control. The shell supplies this when it can genuinely
    /// present the existing diagnostics surface.
    let onOpenDiagnostics: (() -> Void)?
    /// Hive-only account surface. Nil for every other integration and for
    /// read-only sample detail, so no dead section appears there.
    var hiveHolidayBackend: (any HiveHolidayModeBackend)? = nil

    init(
        state: IntegrationDetailViewState,
        removalConfirmation: IntegrationRemovalConfirmation? = nil,
        onRefresh: @escaping () -> Void = {},
        onAddTapoHost: ((String) -> Void)? = nil,
        onRemoveTapoHost: ((String) -> Void)? = nil,
        onSignIn: @escaping () -> Void = {},
        onSignOut: @escaping () -> Void = {},
        onRequestRemoval: @escaping () -> Void = {},
        onConfirmRemoval: @escaping () -> Void = {},
        onCancelRemoval: @escaping () -> Void = {},
        onOpenDiagnostics: (() -> Void)? = nil,
        hiveHolidayBackend: (any HiveHolidayModeBackend)? = nil
    ) {
        self.hiveHolidayBackend = hiveHolidayBackend
        self.state = state
        self.removalConfirmation = removalConfirmation
        self.onRefresh = onRefresh
        self.onAddTapoHost = onAddTapoHost
        self.onRemoveTapoHost = onRemoveTapoHost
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
                healthSection
                if state.authenticationStatus != nil || state.actionAvailability.canSignIn {
                    authenticationSection
                }
                if state.isRefreshing || state.actionAvailability.canRefresh || state.actionAvailability.refreshDisabledReason != nil {
                    actionsSection
                }
                if state.kind == .hive, let hiveHolidayBackend {
                    IntegrationDetailSection(title: "Holiday mode") {
                        HiveHolidayModeSection(
                            backend: hiveHolidayBackend,
                            readOnly: !state.actionAvailability.canRefresh && !state.actionAvailability.canSignIn
                        )
                    }
                }
                if state.kind == .tapo {
                    IntegrationDetailSection(title: "Find a Tapo device") {
                        Text("Enter the device’s local IPv4 address from your router or Tapo app.")
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                        TextField("192.168.1.100", text: $manualIP)
                            .keyboardType(.numbersAndPunctuation)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .textFieldStyle(.roundedBorder)
                            .frame(minHeight: Theme.HitTarget.minimum)
                            .disabled(onAddTapoHost == nil)
                            .accessibilityIdentifier("integrations.tapo.manualIP")
                        Button(state.actionAvailability.canRefresh ? "Save address and discover" : "Save address") {
                            // The typed address is kept: if the probe fails the
                            // owner can see and correct exactly what was sent
                            // instead of retyping it.
                            onAddTapoHost?(manualIP.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                        .buttonStyle(.integrationAction(.secondary))
                        .disabled(onAddTapoHost == nil || !TapoAdapter.isValidManualIPv4(manualIP.trimmingCharacters(in: .whitespacesAndNewlines)))

                        if !state.manualHosts.isEmpty {
                            Text("Addresses you entered")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(Theme.Colors.textSecondary.color)
                                .accessibilityIdentifier("integrations.tapo.manualHeader")
                            ForEach(state.manualHosts, id: \.self) { host in
                                TapoHostRow(
                                    host: host,
                                    isDiscovered: false,
                                    canRetry: state.actionAvailability.canRefresh,
                                    onRetry: { manualIP = host; onAddTapoHost?(host) },
                                    onRemove: onRemoveTapoHost.map { remove in { remove(host) } }
                                )
                            }
                        }
                        if !state.discoveredHosts.isEmpty {
                            Text("Found by discovery")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(Theme.Colors.textSecondary.color)
                                .accessibilityIdentifier("integrations.tapo.discoveredHeader")
                            ForEach(state.discoveredHosts, id: \.self) { host in
                                TapoHostRow(
                                    host: host,
                                    isDiscovered: true,
                                    canRetry: state.actionAvailability.canRefresh,
                                    onRetry: {
                                        // Discovery retry is an explicit refresh; the
                                        // address itself is already saved.
                                        onRefresh()
                                    },
                                    onRemove: onRemoveTapoHost.map { remove in { remove(host) } }
                                )
                            }
                        }
                    }
                }
                advancedSection
            }
            .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
            .padding(.vertical, Theme.Spacing.horizontalScreenMargin)
            .background(ImmediateScrollTouches())
        }
        .background(WallpaperBackground())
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
            } else if state.actionAvailability.canRefresh {
                Button("Refresh \(state.displayName)") {
                    onRefresh()
                }
                .buttonStyle(.integrationAction(state.actionAvailability.canSignIn ? .secondary : .primary))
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
            if state.actionAvailability.canSignOut || state.actionAvailability.canRemove {
                Text("Signing out keeps cached devices. Removing an integration requires confirmation.")
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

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

            if state.showsDiagnosticsAction, let onOpenDiagnostics {
                Button("Open diagnostics", action: onOpenDiagnostics)
                    .buttonStyle(.integrationAction(.secondary))
            }
            if state.actionAvailability.canSignOut {
                Button("Sign out", action: onSignOut)
                    .buttonStyle(.integrationAction(.secondary))
            }
            if state.actionAvailability.canRemove {
                Button("Remove \(state.displayName)", action: onRequestRemoval)
                    .buttonStyle(.integrationAction(.destructive))
            }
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

/// One saved address with its own retry and remove, labelled by provenance so
/// a typed address is never confused with one discovery found.
private struct TapoHostRow: View {
    let host: String
    let isDiscovered: Bool
    let canRetry: Bool
    let onRetry: () -> Void
    let onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: Theme.Spacing.controlRow) {
            Image(systemName: isDiscovered ? "wifi" : "keyboard")
                .foregroundColor(Theme.Colors.textSecondary.color)
                .accessibilityHidden(true)
            Text(host)
                .font(.callout.monospacedDigit())
                .foregroundColor(Theme.Colors.textPrimary.color)
                .layoutPriority(1)
            Spacer(minLength: 0)
            Button("Retry", action: onRetry)
                .buttonStyle(.integrationAction(.secondary))
                .disabled(!canRetry)
                .accessibilityIdentifier("integrations.tapo.retry.\(host)")
            if let onRemove {
                Button("Remove", action: onRemove)
                    .buttonStyle(.integrationAction(.secondary))
                    .accessibilityIdentifier("integrations.tapo.remove.\(host)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(isDiscovered ? "Discovered" : "Entered") address \(host)")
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
