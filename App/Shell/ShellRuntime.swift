import Combine
import Foundation
import HomeAppCore
import HomeCore

/// Narrow action boundary used by shell views. Production actions forward to
/// the one app-owned `HomeStore`; read-only sample actions deliberately do
/// nothing rather than imitating a backend.
@MainActor
final class ShellActions {
    var didDispatchCommand: (() -> Void)?
    private let submitHandler: (DeviceCommand, DeviceID) -> CommandSubmissionOutcome?
    private let toggleFavouriteHandler: (DeviceID) -> Bool
    private let clearErrorHandler: (PendingCommandKey) -> Void
    private let approveSensitiveHandler: (UUID) -> CommandSubmissionOutcome?
    private let cancelSensitiveHandler: (UUID) -> Bool
    private let refreshActivityHandler: () -> Void
    private let automationAdapterResolver: (DeviceID) async throws -> any DeviceAutomationControllingAdapter
    private let createRoomHandler: (String) async throws -> Room
    private let renameRoomHandler: (RoomID, String) async throws -> Room
    private let deleteRoomHandler: (RoomID) async throws -> Void
    private let assignRoomHandler: (DeviceID, RoomID?) async throws -> Void

    /// True only for the deterministic sample model. Views use this to answer
    /// a user interaction with explicit read-only copy instead of silently
    /// swallowing a proposal or pretending that a write succeeded.
    let isReadOnly: Bool

    init(
        submit: @escaping (DeviceCommand, DeviceID) -> CommandSubmissionOutcome?,
        toggleFavourite: @escaping (DeviceID) -> Bool,
        clearError: @escaping (PendingCommandKey) -> Void,
        approveSensitive: @escaping (UUID) -> CommandSubmissionOutcome? = { _ in nil },
        cancelSensitive: @escaping (UUID) -> Bool = { _ in false },
        refreshActivity: @escaping () -> Void = {},
        automationAdapterResolver: @escaping (DeviceID) async throws -> any DeviceAutomationControllingAdapter = { _ in
            throw HomeCoreError.unsupported("Device-local automation is unavailable here")
        },
        createRoom: @escaping (String) async throws -> Room = { _ in
            throw HomeCoreError.unsupported("Room management is unavailable here")
        },
        renameRoom: @escaping (RoomID, String) async throws -> Room = { _, _ in
            throw HomeCoreError.unsupported("Room management is unavailable here")
        },
        deleteRoom: @escaping (RoomID) async throws -> Void = { _ in
            throw HomeCoreError.unsupported("Room management is unavailable here")
        },
        assignRoom: @escaping (DeviceID, RoomID?) async throws -> Void = { _, _ in
            throw HomeCoreError.unsupported("Room assignment is unavailable here")
        },
        isReadOnly: Bool = false
    ) {
        self.submitHandler = submit
        self.toggleFavouriteHandler = toggleFavourite
        self.clearErrorHandler = clearError
        self.approveSensitiveHandler = approveSensitive
        self.cancelSensitiveHandler = cancelSensitive
        self.refreshActivityHandler = refreshActivity
        self.automationAdapterResolver = automationAdapterResolver
        self.createRoomHandler = createRoom
        self.renameRoomHandler = renameRoom
        self.deleteRoomHandler = deleteRoom
        self.assignRoomHandler = assignRoom
        self.isReadOnly = isReadOnly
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
            },
            approveSensitive: { id in
                store.approveSensitiveCommand(id: id)
            },
            cancelSensitive: { id in
                store.cancelSensitiveCommand(id: id)
            },
            refreshActivity: {
                Task {
                    await store.refreshAll()
                }
            },
            automationAdapterResolver: { deviceID in
                try await store.automationAdapter(for: deviceID)
            },
            createRoom: { name in
                try await store.createRoom(named: name)
            },
            renameRoom: { id, name in
                try await store.renameRoom(id: id, to: name)
            },
            deleteRoom: { id in
                try await store.deleteRoom(id: id)
            },
            assignRoom: { deviceID, roomID in
                try await store.assignDevice(deviceID, to: roomID)
            }
        )
    }

    static func readOnly() -> ShellActions {
        let sampleAdapter = SampleAutomationAdapter()
        return ShellActions(
            submit: { _, _ in nil },
            toggleFavourite: { _ in false },
            clearError: { _ in },
            automationAdapterResolver: { deviceID in
                guard SampleAutomationData.snapshot(for: deviceID) != nil else {
                    throw HomeCoreError.unsupported("Sample device has no automation components")
                }
                return sampleAdapter
            },
            isReadOnly: true
        )
    }

    @discardableResult
    func submitCommand(_ command: DeviceCommand, on deviceID: DeviceID) -> CommandSubmissionOutcome? {
        let outcome = submitHandler(command, deviceID)
        didDispatchCommand?()
        return outcome
    }

    @discardableResult
    func toggleFavourite(_ deviceID: DeviceID) -> Bool {
        toggleFavouriteHandler(deviceID)
    }

    func clearCommandError(for key: PendingCommandKey) {
        clearErrorHandler(key)
    }

    /// Approves exactly one sensitive-command request previously produced by
    /// HomeStore's central `.confirmationRequired` outcome. There is no detail-
    /// view or adapter shortcut around this method.
    @discardableResult
    func approveSensitiveCommand(id: UUID) -> CommandSubmissionOutcome? {
        let outcome = approveSensitiveHandler(id)
        didDispatchCommand?()
        return outcome
    }

    /// Cancels exactly one unapproved sensitive-command request. Cancellation
    /// is explicit and never executes the command.
    @discardableResult
    func cancelSensitiveCommand(id: UUID) -> Bool {
        cancelSensitiveHandler(id)
    }

    /// Explicit user-requested snapshot refresh. The closure owns task hopping
    /// so the reusable activity view remains synchronous and timer-free.
    func refreshActivity() {
        refreshActivityHandler()
    }

    /// Resolves the current automation adapter for one device. Resolution is
    /// fresh per call so reauthentication never leaves writes going to a
    /// stale adapter object.
    func automationAdapter(for deviceID: DeviceID) async throws -> any DeviceAutomationControllingAdapter {
        try await automationAdapterResolver(deviceID)
    }

    // MARK: - Rooms

    @discardableResult
    func createRoom(named name: String) async throws -> Room {
        try await createRoomHandler(name)
    }

    @discardableResult
    func renameRoom(id: RoomID, to name: String) async throws -> Room {
        try await renameRoomHandler(id, name)
    }

    func deleteRoom(id: RoomID) async throws {
        try await deleteRoomHandler(id)
    }

    func assignDevice(_ deviceID: DeviceID, to roomID: RoomID?) async throws {
        try await assignRoomHandler(deviceID, roomID)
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
    /// Tells the live model which device sheet is open so only that device's
    /// detail model is built on each store tick. Sample/snapshot models carry
    /// every detail already and ignore this.
    func setVisibleDetailDevice(_ deviceID: DeviceID?)
}

extension ShellPresentationProviding {
    func setVisibleDetailDevice(_ deviceID: DeviceID?) {}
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
    private var presentationCache = ShellPresentationCache()
    private var visibleDetailDeviceID: DeviceID?

    init(store: HomeStore) {
        self.store = store
        self.actions = ShellActions(store: store)
        let initialSnapshot = Self.makeSnapshot(store: store)
        self.snapshot = initialSnapshot
        self.presentation = ShellPresentationFactory.makePresentation(snapshot: initialSnapshot)
        actions.didDispatchCommand = { [weak self] in self?.rebuildNow() }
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

    func setVisibleDetailDevice(_ deviceID: DeviceID?) {
        guard visibleDetailDeviceID != deviceID else { return }
        visibleDetailDeviceID = deviceID
        presentation = presentationCache.makePresentation(
            snapshot: snapshot,
            detailDeviceIDs: deviceID.map { [$0] } ?? []
        )
    }

    private func rebuildNow() {
        let newSnapshot = Self.makeSnapshot(store: store)
        guard newSnapshot != snapshot else { return }
        snapshot = newSnapshot
        // Sections are cached when only freshness/observation metadata or
        // activity changed; details are built only for the visible sheet.
        presentation = presentationCache.makePresentation(
            snapshot: newSnapshot,
            detailDeviceIDs: visibleDetailDeviceID.map { [$0] } ?? []
        )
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
