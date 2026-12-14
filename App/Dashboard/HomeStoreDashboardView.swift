import Combine
import SwiftUI
import HomeAppCore
import HomeCore

/// Narrowly scoped dashboard presentation adapter over `HomeStore`.
///
/// This object does not consume or reinterpret HomeCore events. `HomeStore`
/// already owns the subscribe-before-seed event stream and publishes
/// authoritative snapshots; this adapter merely combines those published
/// snapshots into immutable dashboard presentation when they change.
@MainActor
final class DashboardPresentationModel: ObservableObject {
    @Published private(set) var presentation: DashboardPresentation

    private var cancellables: Set<AnyCancellable> = []

    init(store: HomeStore, locale: Locale = .current) {
        presentation = Self.makePresentation(store: store, locale: locale)

        let snapshotInputs = Publishers.CombineLatest4(
            store.$devices,
            store.$rooms,
            store.$favouriteDeviceIDs,
            store.$pendingCommands
        )
        let commandAndHealthInputs = Publishers.CombineLatest3(
            store.$commandErrors,
            store.$adapterHealth,
            store.$integrations
        )

        Publishers.CombineLatest(snapshotInputs, commandAndHealthInputs)
            // HomeStore publishes batch snapshot refreshes as several adjacent
            // @Published assignments. Coalesce that same-runloop burst into one
            // presentation rebuild: sorting, grouping and DateFormatter work
            // must stay out of SwiftUI body on the A8 budget, and repeating it
            // once per snapshot property would be avoidable wasted work.
            .debounce(for: .zero, scheduler: DispatchQueue.main)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] outputs in
                guard let self else { return }
                let (snapshotOutput, commandOutput) = outputs
                let (devices, rooms, favouriteIDs, pendingCommands) = snapshotOutput
                let (commandErrors, adapterHealth, integrations) = commandOutput
                let nextPresentation = DashboardPresenter.makePresentation(
                    devices: devices,
                    rooms: rooms,
                    favouriteDeviceIDs: favouriteIDs,
                    pendingCommands: pendingCommands,
                    commandErrors: commandErrors,
                    adapterHealth: adapterHealth,
                    integrations: integrations,
                    locale: locale
                )
                if self.presentation != nextPresentation {
                    self.presentation = nextPresentation
                }
            }
            .store(in: &cancellables)
    }

    private static func makePresentation(store: HomeStore, locale: Locale) -> DashboardPresentation {
        DashboardPresenter.makePresentation(
            devices: store.devices,
            rooms: store.rooms,
            favouriteDeviceIDs: store.favouriteDeviceIDs,
            pendingCommands: store.pendingCommands,
            commandErrors: store.commandErrors,
            adapterHealth: store.adapterHealth,
            integrations: store.integrations,
            locale: locale
        )
    }
}

/// Composition adapter that connects the reusable dashboard to the existing
/// `HomeStore` command path. It intentionally does not implement detail
/// controls: the detail action remains an injected hook owned by a parallel
/// component/final composition.
struct HomeStoreDashboardView: View {
    private let store: HomeStore
    private let focusedRoomID: RoomID?
    private let reservedOverlayHeight: CGFloat
    private let detailAction: (DeviceID) -> Void

    @StateObject private var presentationModel: DashboardPresentationModel

    init(
        store: HomeStore,
        focusedRoomID: RoomID? = nil,
        reservedOverlayHeight: CGFloat = DashboardCompositionLayout.defaultReservedOverlayHeight,
        detailAction: @escaping (DeviceID) -> Void
    ) {
        self.store = store
        self.focusedRoomID = focusedRoomID
        self.reservedOverlayHeight = reservedOverlayHeight
        self.detailAction = detailAction
        self._presentationModel = StateObject(wrappedValue: DashboardPresentationModel(store: store))
    }

    var body: some View {
        HomeDashboardView(
            presentation: presentationModel.presentation,
            focusedRoomID: focusedRoomID,
            reservedOverlayHeight: reservedOverlayHeight,
            powerAction: performPowerAction,
            detailAction: detailAction
        )
    }

    private func performPowerAction(for tile: DeviceTilePresentation) {
        guard tile.isQuickPowerEnabled, let targetPower = tile.quickPowerTarget else { return }
        // This is deliberately the same HomeStore validation, duplicate
        // prevention, pending and rollback path used by all product controls.
        _ = store.submitCommand(.setPower(targetPower), on: tile.id)
    }
}
