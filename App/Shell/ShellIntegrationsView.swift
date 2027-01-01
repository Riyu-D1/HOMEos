import SwiftUI
import HomeCore

/// Read-only sample integration chrome copy. Diagnostics remains explicitly
/// labelled as the live runtime rather than sample data becoming a fake backend.
enum ShellSampleIntegrationPresentation {
    static let readOnlyNotice = "Sample integration data is read-only. Sign-in, refresh, sign-out and removal are unavailable here; Diagnostics uses the real HOMEos runtime."

    static func detailState(for row: IntegrationRowState) -> IntegrationDetailViewState {
        IntegrationDetailViewState(
            id: row.id,
            kind: row.kind,
            displayName: row.displayName,
            health: row.health,
            authenticationStatus: row.authenticationStatus,
            authenticationIsActive: row.authenticationIsActive,
            isRefreshing: row.isRefreshing,
            isSigningOut: false,
            isRemoving: false,
            actionAvailability: row.actionAvailability,
            showsDiagnosticsAction: true
        )
    }
}

/// Live integrations destination backed by the single production coordinator.
/// The coordinator owns operation/auth state and generation-safe reloading; this
/// view only embeds the reusable UI and forwards explicit callbacks to it.
struct LiveShellIntegrationsView<DiagnosticsContent: View>: View {
    @ObservedObject var coordinator: IntegrationSettingsCoordinator
    let invalidationInput: ShellIntegrationInvalidationInput
    let diagnosticsContent: DiagnosticsContent

    @State private var navigationSelection: IntegrationID?

    var body: some View {
        IntegrationsListView(
            state: coordinator.listViewState,
            onSelect: { integrationID in
                navigationSelection = integrationID
            },
            onAdd: { kind in
                Task {
                    await coordinator.addIntegration(kind: kind)
                }
            },
            onRefresh: { integrationID in
                Task {
                    await coordinator.refreshIntegration(id: integrationID)
                }
            },
            onSignIn: { integrationID in
                coordinator.startAuthentication(for: integrationID)
            }
        )
        .navigationTitle("Integrations")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shell.integrations")
        .background(programmaticNavigationLink)
        .task {
            await coordinator.reload()
        }
        .onChange(of: invalidationInput) { _ in
            // HomeStore has already observed the authoritative invalidation.
            // The coordinator re-reads through its backend with generation
            // protection rather than the shell copying adapter state around it.
            Task {
                await coordinator.reload()
            }
        }
    }

    private var programmaticNavigationLink: some View {
        NavigationLink(
            destination: LiveShellIntegrationNavigationDestination(
                selection: $navigationSelection,
                coordinator: coordinator,
                diagnosticsContent: diagnosticsContent
            ),
            isActive: Binding(
                get: { navigationSelection != nil },
                set: { isActive in
                    if !isActive {
                        navigationSelection = nil
                    }
                }
            )
        ) {
            EmptyView()
        }
        .isDetailLink(false)
        .hidden()
    }
}

private struct LiveShellIntegrationNavigationDestination<DiagnosticsContent: View>: View {
    @Binding var selection: IntegrationID?
    @ObservedObject var coordinator: IntegrationSettingsCoordinator
    let diagnosticsContent: DiagnosticsContent

    var body: some View {
        if let integrationID = selection {
            LiveShellIntegrationDetailView(
                coordinator: coordinator,
                integrationID: integrationID,
                diagnosticsContent: diagnosticsContent
            )
        } else {
            EmptyView()
        }
    }
}

private struct LiveShellIntegrationDetailView<DiagnosticsContent: View>: View {
    @ObservedObject var coordinator: IntegrationSettingsCoordinator
    let integrationID: IntegrationID
    let diagnosticsContent: DiagnosticsContent

    @State private var showsDiagnostics = false
    @State private var holidayBackend: (any HiveHolidayModeBackend)?

    var body: some View {
        if let state = coordinator.detailViewState(for: integrationID, showsDiagnosticsAction: true) {
            IntegrationDetailView(
                state: state,
                removalConfirmation: relevantRemovalConfirmation,
                onRefresh: {
                    Task {
                        await coordinator.refreshIntegration(id: integrationID)
                    }
                },
                onAddTapoHost: state.kind == .tapo ? { host in
                    Task { await coordinator.addTapoManualHost(id: integrationID, host: host) }
                } : nil,
                onRemoveTapoHost: state.kind == .tapo ? { host in
                    Task { await coordinator.removeTapoHost(id: integrationID, host: host) }
                } : nil,
                onSignIn: {
                    coordinator.startAuthentication(for: integrationID)
                },
                onSignOut: {
                    Task {
                        await coordinator.signOutIntegration(id: integrationID)
                    }
                },
                onRequestRemoval: {
                    coordinator.requestRemoveIntegration(id: integrationID)
                },
                onConfirmRemoval: {
                    Task {
                        await coordinator.confirmRemoveIntegration()
                    }
                },
                onCancelRemoval: {
                    coordinator.cancelRemoveIntegration()
                },
                onOpenDiagnostics: {
                    showsDiagnostics = true
                },
                hiveHolidayBackend: holidayBackend
            )
            .navigationTitle(state.displayName)
            .background(
                NavigationLink(
                    destination: diagnosticsContent,
                    isActive: $showsDiagnostics
                ) {
                    EmptyView()
                }
                .isDetailLink(false)
                .hidden()
            )
            .task {
                guard state.kind == .hive else { return }
                holidayBackend = await coordinator.hiveHolidayBackend(for: integrationID)
            }
        } else {
            VStack(spacing: Theme.Spacing.controlRow) {
                Spacer()
                Text("This integration is no longer configured.")
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .multilineTextAlignment(.center)
                Text("Go back to Integrations to see connected services.")
                    .font(.body)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            .padding(Theme.Detail.outerPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(WallpaperBackground())
            .navigationTitle("Integration")
            .accessibilityIdentifier("shell.integrations.missing")
        }
    }

    private var relevantRemovalConfirmation: IntegrationRemovalConfirmation? {
        guard let confirmation = coordinator.removalConfirmationState.awaitingConfirmation,
              confirmation.integrationID == integrationID else {
            return nil
        }
        return confirmation
    }
}

/// Deterministic sample integrations surface. It reuses the merged list/detail
/// components but its model has all write actions disabled before reaching the
/// view. Diagnostics remains available only as the clearly labelled live
/// advanced escape hatch used by the rest of sample mode.
struct SampleShellIntegrationsView<DiagnosticsContent: View>: View {
    let state: IntegrationListViewState
    let diagnosticsContent: DiagnosticsContent

    @State private var navigationSelection: IntegrationID?

    var body: some View {
        IntegrationsListView(
            state: state,
            onSelect: { integrationID in
                navigationSelection = integrationID
            },
            // The corresponding controls are absent/disabled in the read-only
            // model. These callbacks therefore cannot be reached as writes.
            onAdd: { _ in },
            onRefresh: { _ in },
            onSignIn: { _ in }
        )
        .navigationTitle("Integrations")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shell.integrations")
        .background(programmaticNavigationLink)
        .safeAreaInset(edge: .top, spacing: 0) {
            Text(ShellSampleIntegrationPresentation.readOnlyNotice)
                .font(.footnote)
                .foregroundColor(Theme.StateColors.warning.color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
                .padding(.vertical, Theme.Spacing.headerToContent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.Colors.surface.color)
                .accessibilityIdentifier("shell.integrations.sampleNotice")
        }
    }

    private var programmaticNavigationLink: some View {
        NavigationLink(
            destination: SampleShellIntegrationNavigationDestination(
                selection: $navigationSelection,
                state: state,
                diagnosticsContent: diagnosticsContent
            ),
            isActive: Binding(
                get: { navigationSelection != nil },
                set: { isActive in
                    if !isActive {
                        navigationSelection = nil
                    }
                }
            )
        ) {
            EmptyView()
        }
        .isDetailLink(false)
        .hidden()
    }
}

private struct SampleShellIntegrationNavigationDestination<DiagnosticsContent: View>: View {
    @Binding var selection: IntegrationID?
    let state: IntegrationListViewState
    let diagnosticsContent: DiagnosticsContent

    var body: some View {
        if let integrationID = selection,
           let row = state.rows.first(where: { $0.id == integrationID }) {
            SampleShellIntegrationDetailView(
                row: row,
                diagnosticsContent: diagnosticsContent
            )
        } else {
            Text("This sample integration is not available.")
                .font(.body)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .padding(Theme.Detail.outerPadding)
                .navigationTitle("Integration")
        }
    }
}

private struct SampleShellIntegrationDetailView<DiagnosticsContent: View>: View {
    let row: IntegrationRowState
    let diagnosticsContent: DiagnosticsContent

    @State private var showsDiagnostics = false

    var body: some View {
        IntegrationDetailView(
            state: ShellSampleIntegrationPresentation.detailState(for: row),
            removalConfirmation: nil,
            onOpenDiagnostics: {
                showsDiagnostics = true
            }
        )
        .navigationTitle(row.displayName)
        .background(
            NavigationLink(
                destination: diagnosticsContent,
                isActive: $showsDiagnostics
            ) {
                EmptyView()
            }
            .isDetailLink(false)
            .hidden()
        )
    }
}


// Keep authentication and operation alerts on the visible shell even when
// an integration detail has pushed the list offscreen on iPadOS 15.
struct IntegrationPresentationHost<Content: View>: View {
    @ObservedObject var coordinator: IntegrationSettingsCoordinator
    let content: Content

    var body: some View {
        content
            .sheet(item: coordinator.authenticationPresentationBinding) { _ in
                IntegrationAuthenticationCoordinatorView(coordinator: coordinator)
            }
            .alert(item: coordinator.operationAlertPresentationBinding) { operationAlert in
                Alert(
                    title: Text(operationAlert.title),
                    message: Text(operationAlert.message),
                    dismissButton: .default(Text("OK")) {
                        coordinator.dismissOperationAlert()
                    }
                )
            }
    }
}

extension View {
    @ViewBuilder
    func integrationPresentations(coordinator: IntegrationSettingsCoordinator?) -> some View {
        if let coordinator {
            IntegrationPresentationHost(coordinator: coordinator, content: self)
        } else {
            self
        }
    }
}
