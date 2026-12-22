import SwiftUI
import HomeCore

/// Reusable integration list. The view owns no backend, navigation shell or
/// adapter objects; a parent supplies snapshot state and receives explicit
/// callbacks for selection, add, refresh and sign-in.
struct IntegrationsListView: View {
    let state: IntegrationListViewState
    let onSelect: (IntegrationID) -> Void
    let onAdd: (IntegrationKind) -> Void
    let onRefresh: (IntegrationID) -> Void
    let onSignIn: (IntegrationID) -> Void

    init(
        state: IntegrationListViewState,
        onSelect: @escaping (IntegrationID) -> Void = { _ in },
        onAdd: @escaping (IntegrationKind) -> Void = { _ in },
        onRefresh: @escaping (IntegrationID) -> Void = { _ in },
        onSignIn: @escaping (IntegrationID) -> Void = { _ in }
    ) {
        self.state = state
        self.onSelect = onSelect
        self.onAdd = onAdd
        self.onRefresh = onRefresh
        self.onSignIn = onSignIn
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Theme.Spacing.tileSpacing) {
                if state.isEmpty {
                    emptyState
                } else {
                    ForEach(state.rows) { row in
                        IntegrationRowView(
                            row: row,
                            onSelect: { onSelect(row.id) },
                            onRefresh: { onRefresh(row.id) },
                            onSignIn: { onSignIn(row.id) }
                        )
                    }
                }

                if !state.isEmpty && !state.availableKinds.isEmpty {
                    addIntegrationSection
                }
            }
            .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
            .padding(.vertical, Theme.Spacing.horizontalScreenMargin)
            .background(ImmediateScrollTouches())
        }
        .background(WallpaperBackground())
        .accessibilityIdentifier("integrations.list")
    }

    private var emptyState: some View {
        VStack(alignment: .center, spacing: Theme.Spacing.controlRow) {
            Image(systemName: "house.fill")
                .font(.system(size: Theme.Detail.symbolSize))
                .foregroundColor(Theme.Colors.textSecondary.color)
                .accessibilityHidden(true)
            Text(IntegrationCopy.emptyState)
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .multilineTextAlignment(.center)
            Text("Add Tapo, Hive or Ring to connect devices to HOMEos.")
                .font(.body)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            AddIntegrationMenu(availableKinds: state.availableKinds, onAdd: onAdd)
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.Spacing.horizontalScreenMargin)
        .integrationPanel()
        // `.contain` keeps the Add integration menu's own identifier reachable.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("integrations.emptyState")
    }

    private var addIntegrationSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text("Add integration")
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary.color)
            Text("Choose a supported integration type.")
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
            AddIntegrationMenu(availableKinds: state.availableKinds, onAdd: onAdd)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.horizontalScreenMargin)
        .integrationPanel()
        // `.contain` keeps the Add integration menu's own identifier reachable.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("integrations.addSection")
    }
}

private struct AddIntegrationMenu: View {
    let availableKinds: [IntegrationKind]
    let onAdd: (IntegrationKind) -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            Button {
                expanded.toggle()
            } label: {
                Label("Add integration", systemImage: expanded ? "chevron.up" : SymbolCatalog.status.add.activeName)
            }
            .buttonStyle(.integrationAction(.primary))
            .accessibilityIdentifier("integrations.addIntegration")
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")

            if expanded {
                ForEach(availableKinds, id: \.self) { kind in
                    Button(IntegrationCatalog.displayName(for: kind)) {
                        expanded = false
                        onAdd(kind)
                    }
                    .buttonStyle(.integrationAction(.secondary))
                }
            }
        }
    }
}

private struct IntegrationRowView: View {
    @Environment(\.sizeCategory) private var sizeCategory

    let row: IntegrationRowState
    let onSelect: () -> Void
    let onRefresh: () -> Void
    let onSignIn: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onSelect) {
                HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                        Text(row.displayName)
                            .font(.title3)
                            .fontWeight(.semibold)
                            .foregroundColor(Theme.Colors.textPrimary.color)
                            .fixedSize(horizontal: false, vertical: true)
                        IntegrationHealthStatusLabel(presentation: row.health)
                        if let authenticationStatus = row.authenticationStatus {
                            Text(authenticationStatus)
                                .font(.callout)
                                .foregroundColor(Theme.Colors.textSecondary.color)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: Theme.Spacing.headerToContent)
                    Image(systemName: "chevron.right")
                        .padding(.top, 4)
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.tileInternalPadding)
                .contentShape(Rectangle())
            }
            .buttonStyle(IntegrationRowButtonStyle())
            .accessibilityLabel(rowAccessibilityLabel)
            .accessibilityHint("Opens integration details")
            .accessibilityIdentifier("integrations.row.\(row.id.rawValue)")

            if row.isRefreshing || row.actionAvailability.canRefresh || row.actionAvailability.canSignIn {
                rowActions
            }
        }
        .integrationPanel()
    }

    private var rowActions: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Theme.Colors.separator.color)
                .frame(height: Theme.Border.hairlineWidth)
                .padding(.horizontal, Theme.Spacing.tileInternalPadding)
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                if TileGridLayout.isAccessibilityTextSize(sizeCategory) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.adjacentControlSeparation) {
                        refreshControl
                        signInControl
                    }
                } else {
                    HStack(spacing: Theme.Spacing.adjacentControlSeparation) {
                        refreshControl
                        signInControl
                    }
                }

                if let refreshDisabledReason = row.actionAvailability.refreshDisabledReason, !row.isRefreshing {
                    Text(refreshDisabledReason)
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.tileInternalPadding)
        }
    }

    @ViewBuilder
    private var refreshControl: some View {
        if row.isRefreshing {
            Button("Refreshing \(row.displayName)…") {}
                .buttonStyle(.integrationAction(.secondary))
                .disabled(true)
                .accessibilityLabel("Refreshing \(row.displayName)")
        } else if row.actionAvailability.canRefresh {
            Button("Refresh") {
                onRefresh()
            }
            .buttonStyle(.integrationAction(.secondary))
            .accessibilityLabel("Refresh \(row.displayName)")
            .accessibilityIdentifier("integrations.refresh.\(row.id.rawValue)")
        }
    }

    @ViewBuilder
    private var signInControl: some View {
        if row.actionAvailability.canSignIn {
            Button(row.health.actionTitle ?? "Sign in") {
                onSignIn()
            }
            .buttonStyle(.integrationAction(.primary))
            .accessibilityLabel(row.health.actionTitle ?? "Sign in to \(row.displayName)")
            .accessibilityIdentifier("integrations.signIn.\(row.id.rawValue)")
        }
    }

    private var rowAccessibilityLabel: String {
        var components = [row.displayName, row.health.title, row.health.detail]
        if let authenticationStatus = row.authenticationStatus {
            components.append(authenticationStatus)
        }
        return components.joined(separator: ", ")
    }
}

private struct IntegrationRowButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Rectangle()
                    .fill(Theme.Colors.textPrimary.color.opacity(configuration.isPressed ? 0.055 : 0))
            )
            .scaleEffect(
                PressFeedbackScale.resolve(
                    isPressed: configuration.isPressed,
                    reduceMotion: reduceMotion
                )
            )
            .animation(
                PressFeedbackTiming.resolve(reduceMotion: reduceMotion).animation,
                value: configuration.isPressed
            )
    }
}
