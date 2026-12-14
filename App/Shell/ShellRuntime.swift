import Combine
import Foundation
import HomeAppCore
import HomeCore

/// Narrow action boundary used by shell views. Production actions forward to
/// the one app-owned `HomeStore`; read-only sample actions deliberately do
/// nothing rather than imitating a backend.
@MainActor
final class ShellActions {
    private let submitHandler: (DeviceCommand, DeviceID) -> CommandSubmissionOutcome?
    private let toggleFavouriteHandler: (DeviceID) -> Bool
    private let clearErrorHandler: (PendingCommandKey) -> Void

    init(
        submit: @escaping (DeviceCommand, DeviceID) -> CommandSubmissionOutcome?,
        toggleFavourite: @escaping (DeviceID) -> Bool,
        clearError: @escaping (PendingCommandKey) -> Void
    ) {
        self.submitHandler = submit
        self.toggleFavouriteHandler = toggleFavourite
        self.clearErrorHandler = clearError
    }

    convenience init(store: HomeStore) {
        self.init(
            submit: { command, deviceID in
                store.submitCommand(command, on: deviceID)
            },
            toggleFavourite: { deviceID in
                store.toggleFavourite(deviceID)
            },
            clearError: { key in
                store.clearCommandError(for: key)
            }
        )
    }

    static func readOnly() -> ShellActions {
        ShellActions(
            submit: { _, _ in nil },
            toggleFavourite: { _ in false },
            clearError: { _ in }
        )
    }

    @discardableResult
    func submitCommand(_ command: DeviceCommand, on deviceID: DeviceID) -> CommandSubmissionOutcome? {
        submitHandler(command, deviceID)
    }

    @discardableResult
    func toggleFavourite(_ deviceID: DeviceID) -> Bool {
        toggleFavouriteHandler(deviceID)
    }

    func clearCommandError(for key: PendingCommandKey) {
        clearErrorHandler(key)
    }
}

/// Common observed shell-presentation boundary. The live and sample models are
/// different ownership modes, but both expose the same pure presentation and
/// narrow actions so open sheets can continue observing authoritative updates.
@MainActor
protocol ShellPresentationProviding: ObservableObject where ObjectWillChangePublisher == ObservableObjectPublisher {
    var presentation: ShellPresentation { get }
    var actions: ShellActions { get }
    var isSampleMode: Bool { get }
}

/// Deterministic app-owned sample model. It deliberately never mutates: sample
/// mode validates shell rendering/navigation only and does not imitate writes,
/// favourite synchronization or a backend integration.
@MainActor
final class SampleShellModel: ObservableObject, ShellPresentationProviding {
    @Published private(set) var presentation = ShellSampleData.presentation
    let actions = ShellActions.readOnly()
    let isSampleMode = true
}

/// Cached presentation adapter over the single production `HomeStore`.
///
/// `HomeStore` remains the authority and command path. This object only
/// batches its published value changes into the pure shell presentation, so
/// sorting/filtering/activity mapping happen on snapshot invalidation rather
/// than inside every SwiftUI `body` evaluation.
@MainActor
final class HomeStoreShellModel: ObservableObject, ShellPresentationProviding {
    let store: HomeStore
    let actions: ShellActions
    let isSampleMode = false

    @Published private(set) var snapshot: ShellSnapshot
    @Published private(set) var presentation: ShellPresentation

    private var objectWillChangeCancellable: AnyCancellable?
    private var rebuildTask: Task<Void, Never>?

    init(store: HomeStore) {
        self.store = store
        self.actions = ShellActions(store: store)
        let initialSnapshot = Self.makeSnapshot(store: store)
        self.snapshot = initialSnapshot
        self.presentation = ShellPresentationFactory.makePresentation(snapshot: initialSnapshot)
        objectWillChangeCancellable = store.objectWillChange.sink { [weak self] _ in
            self?.scheduleRebuild()
        }
    }

    deinit {
        objectWillChangeCancellable?.cancel()
        rebuildTask?.cancel()
    }

    private func scheduleRebuild() {
        guard rebuildTask == nil else { return }
        rebuildTask = Task { [weak self] in
            // `ObservableObjectPublisher` fires in willSet. Yield once so the
            // in-progress HomeStore property mutation completes, then rebuild
            // once for the whole burst of published snapshot properties.
            await Task.yield()
            guard let self else { return }
            self.rebuildNow()
            self.rebuildTask = nil
        }
    }

    private func rebuildNow() {
        let newSnapshot = Self.makeSnapshot(store: store)
        guard newSnapshot != snapshot else { return }
        snapshot = newSnapshot
        presentation = ShellPresentationFactory.makePresentation(snapshot: newSnapshot)
    }

    private static func makeSnapshot(store: HomeStore) -> ShellSnapshot {
        ShellSnapshot(
            homes: store.homes,
            rooms: store.rooms,
            devices: store.devices,
            integrations: store.integrations,
            adapterHealth: store.adapterHealth,
            loadingState: store.loadingState,
            favouriteDeviceIDs: store.favouriteDeviceIDs,
            pendingCommands: store.pendingCommands,
            commandErrors: store.commandErrors,
            recentActivity: store.recentActivity,
            mode: .live,
            generatedAt: Date()
        )
    }
}
