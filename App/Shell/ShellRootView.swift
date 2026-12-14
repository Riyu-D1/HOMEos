import SwiftUI
import HomeAppCore
import HomeCore

private struct ShellSelectedDevice: Identifiable, Hashable {
    var id: DeviceID
}

/// iPadOS-15-safe product shell root: a double-column `NavigationView` with a
/// compact sidebar. It deliberately uses neither `NavigationSplitView` nor
/// `NavigationStack`, both unavailable on the iPadOS 15 deployment target.
struct ShellRootView<ShellModel: ShellPresentationProviding, DiagnosticsContent: View>: View {
    @ObservedObject var shellModel: ShellModel
    let startupMessage: String?
    let startupError: String?
    let diagnosticsContent: DiagnosticsContent

    @State private var selection: ShellDestination? = .dashboard
    @State private var selectedDevice: ShellSelectedDevice?

    var body: some View {
        NavigationView {
            sidebar
            detailView(for: selection ?? .dashboard)
        }
        .navigationViewStyle(DoubleColumnNavigationViewStyle())
        .sheet(item: $selectedDevice) { selected in
            DeviceDetailSheetHost(
                shellModel: shellModel,
                deviceID: selected.id,
                dismiss: {
                    selectedDevice = nil
                }
            )
        }
    }

    private var sidebar: some View {
        List {
            Section {
                fixedDestinationLink(.dashboard, systemImage: "house.fill")
                fixedDestinationLink(.favourites, systemImage: "star.fill")
                fixedDestinationLink(.activity, systemImage: SymbolCatalog.status.staleHistoryDelayed.activeName)
                fixedDestinationLink(.integrations, systemImage: SymbolCatalog.status.connectivityOnline.activeName)
                fixedDestinationLink(.settings, systemImage: SymbolCatalog.status.settings.activeName)
            }

            Section("Rooms") {
                if shellModel.presentation.sidebarRooms.isEmpty {
                    Text("No rooms yet")
                        .font(.callout)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .accessibilityIdentifier("shell.sidebar.noRooms")
                } else {
                    ForEach(shellModel.presentation.sidebarRooms) { room in
                        roomDestinationLink(room)
                    }
                }
            }
        }
        .listStyle(SidebarListStyle())
        // Cap the compact width without forcing overflow if iPadOS gives the
        // column less space in narrow multitasking presentations.
        .frame(maxWidth: ShellLayout.sidebarWidth)
        .background(SidebarWidthConfigurator())
        .navigationTitle("HOMEos")
        .accessibilityIdentifier("shell.sidebar")
    }

    private func fixedDestinationLink(_ destination: ShellDestination, systemImage: String) -> some View {
        NavigationLink(
            destination: detailView(for: destination),
            tag: destination,
            selection: $selection
        ) {
            Label(destination.title, systemImage: systemImage)
        }
        .accessibilityIdentifier("shell.sidebar.\(destination.id)")
    }

    private func roomDestinationLink(_ room: SidebarRoomPresentation) -> some View {
        let destination = ShellNavigationPresentation.destination(forRoomGroup: room.key)
        return NavigationLink(
            destination: detailView(for: destination),
            tag: destination,
            selection: $selection
        ) {
            Label {
                HStack {
                    Text(room.title)
                        .lineLimit(1)
                    Spacer(minLength: Theme.Spacing.headerToContent)
                    Text(room.countText)
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                }
            } icon: {
                Image(systemName: "square.grid.2x2")
            }
        }
        .accessibilityIdentifier("shell.sidebar.\(destination.id)")
    }

    @ViewBuilder
    private func detailView(for destination: ShellDestination) -> some View {
        switch ShellNavigationPresentation.detailKind(for: destination) {
        case .dashboard(let focus):
            DashboardView(
                presentation: shellModel.presentation.dashboard,
                focusRoom: focus,
                actions: shellModel.actions,
                opensDetail: openDevice
            )
        case .favourites:
            FavouritesView(
                presentation: shellModel.presentation.favourites,
                actions: shellModel.actions,
                opensDetail: openDevice
            )
        case .activity:
            ActivityView(
                rows: shellModel.presentation.activityRows,
                emptyText: shellModel.presentation.activityEmptyText,
                footerText: shellModel.presentation.activityFooterText
            )
        case .integrations:
            IntegrationsView(
                rows: shellModel.presentation.integrations,
                diagnosticsContent: diagnosticsContent
            )
        case .settings:
            SettingsView(
                startupMessage: startupMessage,
                startupError: startupError,
                isSampleMode: shellModel.isSampleMode,
                diagnosticsContent: diagnosticsContent
            )
        }
    }

    private func openDevice(_ deviceID: DeviceID) {
        selectedDevice = ShellSelectedDevice(id: deviceID)
    }
}

/// Sheet host keyed by device identity while continuing to observe the shell
/// model. SwiftUI sheet content closures are not a reliable place to capture a
/// one-off presentation value: pending/error/favourite changes must remain
/// truthful while the sheet is open, so the observed model is the source.
private struct DeviceDetailSheetHost<ShellModel: ShellPresentationProviding>: View {
    @ObservedObject var shellModel: ShellModel
    let deviceID: DeviceID
    let dismiss: () -> Void

    var body: some View {
        if let detail = shellModel.presentation.detailsByDeviceID[deviceID] {
            DeviceDetailSheet(detail: detail, actions: shellModel.actions)
        } else {
            VStack(spacing: Theme.Spacing.sectionSpacing) {
                Spacer()
                Text("This device is no longer available.")
                    .font(.body)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .multilineTextAlignment(.center)
                Button("Done", action: dismiss)
                    .buttonStyle(.shellSecondary)
                Spacer()
            }
            .padding(Theme.Detail.outerPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.Colors.surface.color.ignoresSafeArea())
        }
    }
}

/// Observed production container. The nested shell model publishes cached,
/// precomputed presentations; `ShellRootView` remains a value renderer.
struct LiveShellRootContainer<DiagnosticsContent: View>: View {
    @ObservedObject var shellModel: HomeStoreShellModel
    let startupMessage: String?
    let startupError: String?
    let diagnosticsContent: DiagnosticsContent

    var body: some View {
        ShellRootView(
            shellModel: shellModel,
            startupMessage: startupMessage,
            startupError: startupError,
            diagnosticsContent: diagnosticsContent
        )
    }
}
