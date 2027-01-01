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
    let integrationSettingsCoordinator: IntegrationSettingsCoordinator?
    let hiveScheduleCoordinator: HiveScheduleCoordinator?
    let ringMediaCoordinator: RingMediaCoordinator
    let diagnosticsContent: DiagnosticsContent
    /// Whether the always-on panel behaviours run: the system idle timer is
    /// disabled and the dark ambient display engages after inactivity. Tests
    /// and sample captures opt out because an interaction-eating overlay is
    /// hostile to UI automation; the dedicated-panel product opts in.
    let kioskAmbientEnabled: Bool

    @Environment(\.sizeCategory) private var sizeCategory
    @State private var selection: ShellDestination? = .dashboard
    @StateObject private var kioskMonitor = KioskIdleMonitor.productionDefault()
    @State private var selectedDevice: ShellSelectedDevice?

    private var usesAccessibilitySidebarLayout: Bool {
        TileGridLayout.isAccessibilityTextSize(sizeCategory)
    }

    var body: some View {
        GeometryReader { rootGeometry in
            // Measure the whole scene before `NavigationView` removes the
            // sidebar width. At the owner-critical 1024×768 landscape size the
            // detail column is only about 754 pt wide and is therefore slightly
            // narrower than it is tall; measuring the detail itself would
            // incorrectly apply the portrait three-column cap. Width-based
            // column arithmetic still happens inside the dashboard, so this is
            // only the interface-orientation cap, not a fixed device frame.
            let gridOrientation: TileGridOrientation = rootGeometry.size.width < rootGeometry.size.height
                ? .portrait
                : .landscape
            ZStack {
                NavigationView {
                    sidebar(gridOrientation: gridOrientation)
                    detailView(for: selection ?? .dashboard, gridOrientation: gridOrientation)
                }
                .navigationViewStyle(DoubleColumnNavigationViewStyle())
                .onChange(of: shellModel.presentation.sidebarRooms) { rooms in
                    selection = ShellNavigationPresentation.sanitizedSelection(
                        selection,
                        availableRooms: rooms
                    )
                }
                .sheet(item: $selectedDevice) { selected in
                    DeviceDetailSheetHost(
                        shellModel: shellModel,
                        deviceID: selected.id,
                        hiveScheduleCoordinator: hiveScheduleCoordinator,
                        ringMediaCoordinator: ringMediaCoordinator,
                        dismiss: {
                            shellModel.setVisibleDetailDevice(nil)
                            selectedDevice = nil
                        }
                    )
                }

                if kioskAmbientEnabled {
                    // Zero-size witness to every touch-down in the window; it
                    // is what lets the idle machine notice interaction even
                    // when the touch lands on a control SwiftUI owns entirely.
                    // It also carries the idle-timer policy: the panel must
                    // never truly sleep on duty because the iPad mini 4
                    // cannot wake a dark display from a screen tap. Restored
                    // on disappear so any future non-kiosk context is not
                    // affected.
                    WindowInteractionProbe {
                        kioskMonitor.userInteracted()
                    }
                    .frame(width: 0, height: 0)
                    .onAppear {
                        UIApplication.shared.isIdleTimerDisabled = true
                    }
                    .onDisappear {
                        UIApplication.shared.isIdleTimerDisabled = false
                        AmbientBrightness.restore()
                    }
                    .onChange(of: kioskMonitor.state) { state in
                        // Dim the backlight on the ambient screen and restore
                        // on the first touch (docs/research-notes/wake-to-app.md).
                        if state == .ambient {
                            AmbientBrightness.dim()
                            // A live Ring stream and talk session must stop when
                            // the panel dims: nobody is watching and the A8 must
                            // not decode video all night.
                            NotificationCenter.default.post(name: .homeosRingLiveStopRequested, object: nil)
                        } else {
                            AmbientBrightness.restore()
                            // Never reset `selectedDevice` or `selection` here:
                            // waking must preserve an open sign-in flow or device
                            // sheet with unsaved edits.
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                        AmbientBrightness.restore()
                        if kioskMonitor.state == .ambient {
                            kioskMonitor.userInteracted()
                        }
                    }

                    if kioskMonitor.state == .ambient {
                        // Presented in its own above-sheets window so an open
                        // device sheet or sign-in flow is covered and preserved,
                        // and the waking touch is consumed there instead of
                        // hitting a control underneath.
                        AmbientOverlayWindowPresenter {
                            kioskMonitor.userInteracted()
                        }
                        .frame(width: 0, height: 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.3), value: kioskMonitor.state)
            .integrationPresentations(coordinator: integrationSettingsCoordinator)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                ringMediaCoordinator.handleMemoryWarning()
            }
            .onChange(of: selectedDevice?.id) { deviceID in
                shellModel.setVisibleDetailDevice(deviceID)
            }
        }
    }

    private func sidebar(gridOrientation: TileGridOrientation) -> some View {
        List {
            Section {
                fixedDestinationLink(.dashboard, systemImage: "house.fill", gridOrientation: gridOrientation)
                fixedDestinationLink(.favourites, systemImage: "star.fill", gridOrientation: gridOrientation)
                fixedDestinationLink(.activity, systemImage: SymbolCatalog.status.staleHistoryDelayed.activeName, gridOrientation: gridOrientation)
                fixedDestinationLink(.integrations, systemImage: SymbolCatalog.status.connectivityOnline.activeName, gridOrientation: gridOrientation)
                fixedDestinationLink(.settings, systemImage: SymbolCatalog.status.settings.activeName, gridOrientation: gridOrientation)
            }

            Section("Rooms") {
                if shellModel.presentation.sidebarRooms.isEmpty {
                    Text("No rooms yet")
                        .font(.callout)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .accessibilityIdentifier("shell.sidebar.noRooms")
                } else {
                    ForEach(shellModel.presentation.sidebarRooms) { room in
                        roomDestinationLink(room, gridOrientation: gridOrientation)
                    }
                }
            }
        }
        .listStyle(SidebarListStyle())
        .accentColor(Theme.StateColors.warning.color)
        .background(SidebarWidthConfigurator())
        .navigationTitle("HOMEos")
        // The large navigation title cannot remain legible in a 260 pt
        // sidebar at accessibility text sizes. Inline presentation keeps the
        // same title and Dynamic Type behavior without truncating the brand;
        // standard sizes retain the normal large-title treatment.
        .navigationBarTitleDisplayMode(usesAccessibilitySidebarLayout ? .inline : .automatic)
        .accessibilityIdentifier("shell.sidebar")
    }

    private func fixedDestinationLink(_ destination: ShellDestination, systemImage: String, gridOrientation: TileGridOrientation) -> some View {
        NavigationLink(
            destination: detailView(for: destination, gridOrientation: gridOrientation),
            tag: destination,
            selection: $selection
        ) {
            fixedDestinationLabel(title: destination.title, systemImage: systemImage)
                .background(ImmediateScrollTouches())
        }
        .accessibilityIdentifier("shell.sidebar.fixed.\(destination.id)")
    }

    @ViewBuilder
    private func fixedDestinationLabel(title: String, systemImage: String) -> some View {
        if usesAccessibilitySidebarLayout {
            // At AX1–AX5 the horizontal icon+label row leaves too little width
            // even for ordinary destination names. Stacking the icon gives the
            // full-size text the complete sidebar width and lets it wrap as
            // many lines as needed instead of truncating.
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
                // Destination names are single words; at AX5 even one word
                // can exceed the sidebar, and wrapping then splits it
                // mid-word ("Dash-board"). Shrink to fit on one line instead.
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .allowsTightening(true)
            }
        } else {
            Label(title, systemImage: systemImage)
                .font(.body.weight(.medium))
        }
    }

    private func roomDestinationLink(_ room: SidebarRoomPresentation, gridOrientation: TileGridOrientation) -> some View {
        let destination = ShellNavigationPresentation.destination(forRoomGroup: room.key)
        return NavigationLink(
            destination: detailView(for: destination, gridOrientation: gridOrientation),
            tag: destination,
            selection: $selection
        ) {
            roomDestinationLabel(room)
                .background(ImmediateScrollTouches())
        }
        .accessibilityIdentifier("shell.sidebar.\(destination.id)")
    }

    @ViewBuilder
    private func roomDestinationLabel(_ room: SidebarRoomPresentation) -> some View {
        if usesAccessibilitySidebarLayout {
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                Image(systemName: room.key == .unassigned ? "tray" : "square.grid.2x2")
                    .accessibilityHidden(true)
                Text(room.title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text(room.countText)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Label {
                HStack {
                    Text(room.title)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Theme.Spacing.headerToContent)
                    Text(room.countText)
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                }
            } icon: {
                Image(systemName: room.key == .unassigned ? "tray" : "square.grid.2x2")
            }
        }
    }

    @ViewBuilder
    private func detailView(for destination: ShellDestination, gridOrientation: TileGridOrientation) -> some View {
        switch ShellNavigationPresentation.detailKind(for: destination) {
        case .dashboard(let focus):
            DashboardView(
                presentation: shellModel.presentation.dashboard,
                focusRoom: focus,
                gridOrientation: gridOrientation,
                actions: shellModel.actions,
                opensDetail: openDevice,
                ringMediaCoordinator: ringMediaCoordinator,
                openIntegrations: { selection = .integrations }
            )
        case .favourites:
            FavouritesView(
                presentation: shellModel.presentation.favourites,
                gridOrientation: gridOrientation,
                actions: shellModel.actions,
                opensDetail: openDevice,
                ringMediaCoordinator: ringMediaCoordinator
            )
        case .activity:
            ShellActivityView(
                model: shellModel.presentation.activityTimeline,
                retryAction: shellModel.isSampleMode ? nil : {
                    shellModel.actions.refreshActivity()
                },
                addIntegrationAction: {
                    selection = .integrations
                }
            )
        case .integrations:
            if let integrationSettingsCoordinator {
                LiveShellIntegrationsView(
                    coordinator: integrationSettingsCoordinator,
                    invalidationInput: shellModel.presentation.integrationInvalidationInput,
                    diagnosticsContent: diagnosticsContent
                )
            } else {
                SampleShellIntegrationsView(
                    state: shellModel.presentation.readOnlyIntegrationListState
                        ?? IntegrationListViewState(rows: [], availableKinds: []),
                    diagnosticsContent: diagnosticsContent
                )
            }
        case .settings:
            SettingsView(
                startupMessage: startupMessage,
                startupError: startupError,
                isSampleMode: shellModel.isSampleMode,
                rooms: shellModel.presentation.rooms,
                actions: shellModel.actions,
                diagnosticsContent: diagnosticsContent
            )
        }
    }

    private func openDevice(_ deviceID: DeviceID) {
        // Ask for this device's detail before the sheet renders so the first
        // body evaluation already has it (the live model builds details only
        // for the visible device).
        shellModel.setVisibleDetailDevice(deviceID)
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
    let hiveScheduleCoordinator: HiveScheduleCoordinator?
    let ringMediaCoordinator: RingMediaCoordinator
    let dismiss: () -> Void

    var body: some View {
        if let detail = shellModel.presentation.detailsByDeviceID[deviceID] {
            DeviceDetailSheet(
                detail: detail,
                actions: shellModel.actions,
                hiveScheduleCoordinator: hiveScheduleCoordinator,
                ringMediaCoordinator: ringMediaCoordinator
            )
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
    let integrationSettingsCoordinator: IntegrationSettingsCoordinator
    let hiveScheduleCoordinator: HiveScheduleCoordinator
    let ringMediaCoordinator: RingMediaCoordinator
    let diagnosticsContent: DiagnosticsContent

    var body: some View {
        ShellRootView(
            shellModel: shellModel,
            startupMessage: startupMessage,
            startupError: startupError,
            integrationSettingsCoordinator: integrationSettingsCoordinator,
            hiveScheduleCoordinator: hiveScheduleCoordinator,
            ringMediaCoordinator: ringMediaCoordinator,
            diagnosticsContent: diagnosticsContent,
            // The live shell is the dedicated-panel product surface; the
            // owner brief's always-on behaviours are intrinsic to it.
            kioskAmbientEnabled: true
        )
    }
}
