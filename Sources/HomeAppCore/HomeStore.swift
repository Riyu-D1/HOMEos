import Combine
import Foundation
import HomeCore

/// Main-actor observable application model over the actor-based `HomeController`.
///
/// HomeStore owns no truth of its own for backend devices: `devices` and the other
/// snapshots are replaced only from authoritative `HomeController` reads. Pending
/// commands are stored separately, so failure/timeout rollback is simply removal of
/// the pending overlay and continued presentation of the last confirmed snapshot.
@MainActor
public final class HomeStore: ObservableObject {
    @Published public private(set) var homes: [Home] = []
    @Published public private(set) var rooms: [Room] = []
    @Published public private(set) var devices: [Device] = []
    @Published public private(set) var integrations: [IntegrationInstance] = []
    @Published public private(set) var adapterHealth: [IntegrationID: AdapterHealth] = [:]
    @Published public private(set) var loadingState = LoadingState()
    @Published public private(set) var favouriteDeviceIDs: Set<DeviceID> = []
    @Published public private(set) var pendingCommands: [PendingCommandKey: PendingCommand] = [:]
    @Published public private(set) var commandErrors: [PendingCommandKey: CommandErrorState] = [:]
    @Published public private(set) var sensitiveCommandRequests: [UUID: SensitiveCommandRequest] = [:]
    @Published public private(set) var recentActivity: [HomeEvent] = []

    /// Internal test instrumentation for verifying that bursts are coalesced. It is
    /// deliberately not published; it is not a view-model input.
    var snapshotRefreshCount = 0

    /// Internal test seam used to place a backend mutation in the subscribe/seed
    /// window. It is not public API and is never set by production code.
    var beforeInitialSnapshotReadForTesting: (@MainActor () async -> Void)?

    private let controller: HomeController
    private let favouritesPersistence: DeviceFavouritesPersisting
    private let pendingTimeout: TimeInterval
    private let invalidationCoalescingInterval: TimeInterval
    private let activityEventLimit: Int

    private var eventTask: Task<Void, Never>?
    private var snapshotRefreshTask: Task<Void, Never>?
    private var executionTasks: [PendingCommandKey: Task<CommandResult, Error>] = [:]
    private var timeoutTasks: [PendingCommandKey: Task<Void, Never>] = [:]
    /// Keys whose adapter execution call has already returned. A matching snapshot
    /// observed before that point may be unchanged pre-command state and must not
    /// clear the optimistic pending presentation as though it were confirmation.
    private var executionFinishedPendingKeys: Set<PendingCommandKey> = []
    /// Keys whose completed adapter execution included a post-write verification
    /// refresh. The adapter's explicit verification claim is needed for no-op
    /// writes because some backends deliberately preserve `updatedAt` when the
    /// semantic device state did not change.
    private var verifiedCompletionPendingKeys: Set<PendingCommandKey> = []
    private var needsSnapshotRefresh = false
    private var isObserving = false

    /// - Parameters:
    ///   - pendingTimeout: Maximum time a command remains unconfirmed. The production
    ///     default is 10 seconds, inside the required 8–15 second range. Tests inject
    ///     shorter values rather than relying on long sleeps.
    ///   - invalidationCoalescingInterval: Trailing-edge coalescing window for live
    ///     event invalidations. The production default is 200 ms.
    public init(
        controller: HomeController,
        favouritesPersistence: DeviceFavouritesPersisting = UserDefaultsDeviceFavouritesStore(),
        pendingTimeout: TimeInterval = 10,
        invalidationCoalescingInterval: TimeInterval = 0.2,
        activityEventLimit: Int = 100
    ) {
        self.controller = controller
        self.favouritesPersistence = favouritesPersistence
        self.pendingTimeout = max(0, pendingTimeout)
        self.invalidationCoalescingInterval = max(0, invalidationCoalescingInterval)
        self.activityEventLimit = max(1, activityEventLimit)
        self.favouriteDeviceIDs = favouritesPersistence.loadFavouriteDeviceIDs()
    }

    /// Starts the live-only controller subscription before reading the initial
    /// snapshots. The event bus has no replay; this ordering is required so a backend
    /// invalidation cannot be lost in the subscribe/seed gap. Events arriving while
    /// the explicit seed reads are in progress remain in the stream buffer and are
    /// coalesced into a follow-up authoritative refresh.
    public func start() async {
        guard !isObserving else { return }
        isObserving = true

        let stream = await controller.eventStream()
        eventTask = Task { [weak self] in
            for await event in stream {
                guard let self else { return }
                self.handle(event)
                if Task.isCancelled { return }
            }
        }

        if let beforeInitialSnapshotReadForTesting {
            await beforeInitialSnapshotReadForTesting()
        }
        await refreshSnapshotsNow()
    }

    /// Stops model observation and cancels timeout/execution bookkeeping tasks.
    /// Cancellation of an execution task is advisory for the adapter; HomeStore does
    /// not claim that an already-submitted backend command was undone.
    public func stop() {
        isObserving = false
        needsSnapshotRefresh = false
        eventTask?.cancel()
        eventTask = nil
        snapshotRefreshTask?.cancel()
        snapshotRefreshTask = nil
        for task in executionTasks.values {
            task.cancel()
        }
        for task in timeoutTasks.values {
            task.cancel()
        }
        executionTasks.removeAll()
        timeoutTasks.removeAll()
        executionFinishedPendingKeys.removeAll()
        verifiedCompletionPendingKeys.removeAll()
        pendingCommands.removeAll()
    }

    deinit {
        eventTask?.cancel()
        snapshotRefreshTask?.cancel()
        for task in executionTasks.values {
            task.cancel()
        }
        for task in timeoutTasks.values {
            task.cancel()
        }
    }

    // MARK: - Snapshot observation

    private func handle(_ event: HomeEvent) {
        guard isObserving else { return }
        // Every event kind is treated as an invalidation/activity hint, never as a
        // complete replacement payload. The trailing-edge task below re-reads the
        // authoritative controller snapshots once per burst.
        needsSnapshotRefresh = true
        scheduleCoalescedSnapshotRefresh()
    }

    private func scheduleCoalescedSnapshotRefresh() {
        guard snapshotRefreshTask == nil else { return }
        let interval = invalidationCoalescingInterval
        snapshotRefreshTask = Task { [weak self] in
            if interval > 0 {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            await self?.runCoalescedSnapshotRefresh()
        }
    }

    private func runCoalescedSnapshotRefresh() async {
        while isObserving && needsSnapshotRefresh {
            needsSnapshotRefresh = false
            await refreshSnapshotsNow()
        }
        snapshotRefreshTask = nil
    }

    /// Reads every authoritative snapshot explicitly. This method is used both for
    /// initial seeding and after live invalidations; event payloads are never trusted
    /// as complete device/health state.
    private func refreshSnapshotsNow() async {
        snapshotRefreshCount += 1

        let newHomes = await controller.homes()
        let newRooms = await controller.rooms()
        let newDevices = await controller.devices()
        let newIntegrations = await controller.integrations()
        let newHealth = await controller.adapterHealth()
        let newLoading = await controller.loadingState()
        let newActivity = await controller.recentEvents(limit: activityEventLimit)

        let sortedHomes = newHomes.sorted {
            if $0.name != $1.name { return $0.name < $1.name }
            return $0.id.rawValue < $1.id.rawValue
        }
        let sortedRooms = HomeModelOrganization.sortedRooms(newRooms)
        let sortedDevices = HomeModelOrganization.sortedDevices(newDevices)
        let sortedIntegrations = newIntegrations.sorted {
            if $0.displayName != $1.displayName { return $0.displayName < $1.displayName }
            return $0.id.rawValue < $1.id.rawValue
        }
        // Persistence returns activity newest-first while the in-memory fallback is
        // append-ordered. Normalize presentation ordering here rather than making the
        // view compensate for which backend path supplied the events.
        let sortedActivity = newActivity.sorted {
            if $0.occurredAt != $1.occurredAt { return $0.occurredAt > $1.occurredAt }
            return $0.id.uuidString < $1.id.uuidString
        }

        if homes != sortedHomes { homes = sortedHomes }
        if rooms != sortedRooms { rooms = sortedRooms }
        if devices != sortedDevices { devices = sortedDevices }
        if integrations != sortedIntegrations { integrations = sortedIntegrations }
        if adapterHealth != newHealth { adapterHealth = newHealth }
        if loadingState != newLoading { loadingState = newLoading }
        if recentActivity != sortedActivity { recentActivity = sortedActivity }

        reconcilePendingCommandsWithSnapshots()
    }

    // MARK: - Controller lifecycle and refresh passthroughs

    public func refreshAll() async {
        await controller.refreshAll()
        await refreshSnapshotsNow()
    }

    // MARK: - Room management

    /// Creates a room through the authoritative `HomeController` room API and
    /// refreshes the published snapshot. Nothing is mutated optimistically: the
    /// UI only shows the room once the controller confirms it.
    @discardableResult
    public func createRoom(named name: String) async throws -> Room {
        let room = try await controller.createRoom(name: name)
        await refreshSnapshotsNow()
        return room
    }

    @discardableResult
    public func renameRoom(id: RoomID, to name: String) async throws -> Room {
        let room = try await controller.renameRoom(id: id, to: name)
        await refreshSnapshotsNow()
        return room
    }

    public func deleteRoom(id: RoomID) async throws {
        try await controller.deleteRoom(id: id)
        await refreshSnapshotsNow()
    }

    public func assignDevice(_ deviceID: DeviceID, to roomID: RoomID?) async throws {
        try await controller.assignDevice(deviceID, to: roomID)
        await refreshSnapshotsNow()
    }

    public func refreshIntegration(id: IntegrationID) async throws {
        try await controller.refreshIntegration(id: id)
        await refreshSnapshotsNow()
    }

    public func applicationDidEnterForeground() async {
        await controller.applicationDidEnterForeground()
        await refreshSnapshotsNow()
    }

    public func applicationDidEnterBackground() async {
        await controller.applicationDidEnterBackground()
    }

    // MARK: - Favourites and organization helpers

    public func isFavourite(_ deviceID: DeviceID) -> Bool {
        favouriteDeviceIDs.contains(deviceID)
    }

    /// Toggles an app-local favourite. Unknown IDs can only be removed, not added;
    /// stale favourite IDs left behind by deleted devices remain harmless and are
    /// ignored by `favouriteDevices()`.
    @discardableResult
    public func toggleFavourite(_ deviceID: DeviceID) -> Bool {
        var updated = favouriteDeviceIDs
        if updated.contains(deviceID) {
            updated.remove(deviceID)
        } else {
            guard devices.contains(where: { $0.id == deviceID }) else {
                return false
            }
            updated.insert(deviceID)
        }
        favouriteDeviceIDs = updated
        favouritesPersistence.saveFavouriteDeviceIDs(updated)
        return updated.contains(deviceID)
    }

    public func favouriteDevices() -> [Device] {
        HomeModelOrganization.favouriteDevices(devices: devices, favouriteDeviceIDs: favouriteDeviceIDs)
    }

    public func roomGroups() -> [RoomDeviceGroup] {
        HomeModelOrganization.roomGroups(devices: devices, rooms: rooms)
    }

    public func powerPresentation(for deviceID: DeviceID) -> DevicePowerPresentation? {
        guard let device = devices.first(where: { $0.id == deviceID }) else { return nil }
        let key = PendingCommandKey(deviceID: deviceID, control: .power)
        return DevicePowerPresenter.presentation(
            for: device,
            pendingCommand: pendingCommands[key],
            adapterHealth: adapterHealth[device.integrationID]
        )
    }

    // MARK: - Device-local automation

    /// Resolves the current automation-controlling adapter for a device.
    /// Resolution happens fresh at every call so adapter replacement after
    /// reauthentication never leaves automation writes going to a stale
    /// object. This mirrors the documented adapter-specific helper boundary
    /// used for Hive schedules and Ring media: automation rule lists are
    /// richer than single-value commands and are not facade-routed.
    public func automationAdapter(for deviceID: DeviceID) async throws -> any DeviceAutomationControllingAdapter {
        guard let device = devices.first(where: { $0.id == deviceID }) else {
            throw HomeCoreError.deviceUnavailable("Unknown device \(deviceID.rawValue)")
        }
        guard DeviceAvailability.resolve(
            device: device,
            adapterHealth: adapterHealth[device.integrationID]
        ).canControl else {
            throw HomeCoreError.deviceUnavailable("Device is not available in the current HomeStore snapshot")
        }
        guard let adapter = await controller.adapter(id: device.integrationID) else {
            throw HomeCoreError.notConfigured("No adapter registered for \(device.integrationID.rawValue)")
        }
        guard let automationAdapter = adapter as? any DeviceAutomationControllingAdapter else {
            throw HomeCoreError.unsupported("\(device.name) does not support device-local automation")
        }
        return automationAdapter
    }

    // MARK: - Command submission

    /// Validates and submits a non-blocking command request. Sensitive commands never
    /// reach `HomeController.execute` through this method: they produce a
    /// `.confirmationRequired` outcome and can only continue through
    /// `approveSensitiveCommand(id:)`.
    @discardableResult
    public func submitCommand(_ command: DeviceCommand, on deviceID: DeviceID) -> CommandSubmissionOutcome {
        submitPreparedCommand(command, on: deviceID, requiresSensitiveConfirmation: true)
    }

    /// Explicitly approves one previously returned sensitive-command request. The
    /// request is single-use and is removed before submission so confirmation UI
    /// cannot accidentally execute the same household-affecting command twice.
    @discardableResult
    public func approveSensitiveCommand(id: UUID) -> CommandSubmissionOutcome? {
        guard let request = sensitiveCommandRequests.removeValue(forKey: id) else {
            return nil
        }
        return submitPreparedCommand(request.command, on: request.deviceID, requiresSensitiveConfirmation: false)
    }

    /// Executes a command whose sensitive or bulk approval has already been granted
    /// by an explicit durable confirmation flow outside HomeStore.
    ///
    /// This is intentionally not a general sensitive-command bypass. Normal UI
    /// controls must continue to use `submitCommand` and `approveSensitiveCommand(id:)`
    /// so approval is bound to the exact request shown to the user. This method never
    /// creates a second `SensitiveCommandRequest`; it is for callers such as the AI
    /// confirmation pipeline that have already durably recorded user approval.
    ///
    /// The command uses the same validation, duplicate prevention, pending overlay,
    /// timeout bookkeeping, post-execution refresh, authoritative confirmation, and
    /// rejection/error reconciliation as an approved store submission. Unlike
    /// `submitCommand`, it awaits backend execution and returns the backend
    /// `CommandResult` so AI execution can preserve its sequential result semantics.
    /// Validation, duplicate and availability failures throw before adapter
    /// execution; validation and availability failures also populate
    /// `commandErrors` exactly as ordinary submission does. Duplicate rejection does
    /// not overwrite the existing pending command or its error state, again matching
    /// ordinary submission. For sequential AI batches this deliberately means a
    /// later write to the same device capability is rejected while an earlier write
    /// remains unconfirmed instead of bypassing the store's safety invariant.
    public func executeExternallyApprovedCommand(_ command: DeviceCommand, on deviceID: DeviceID) async throws -> CommandResult {
        let preparation = prepareCommandSubmission(command, on: deviceID, requiresSensitiveConfirmation: false)
        switch preparation {
        case .started(let pending):
            let executionTask = startExecutionTasks(for: pending)
            return try await waitForExecutionResult(executionTask)
        case .duplicate(let existing):
            throw HomeCoreError.commandRejected("A \(existing.control.rawValue) command is already pending for this device")
        case .invalid(_, let validationError):
            throw validationError
        case .unavailable:
            throw HomeCoreError.deviceUnavailable("Device is not available in the current HomeStore snapshot")
        case .confirmationRequired:
            // `requiresSensitiveConfirmation` is false above, so this case is an
            // internal invariant failure rather than a user-correctable state.
            throw HomeCoreError.commandRejected("Unexpected sensitive-command confirmation request")
        }
    }

    /// Returns a narrow executor suitable for injection into `AIAssistantService`.
    /// The closure weakly captures the store and routes every execution through
    /// `executeExternallyApprovedCommand`; it does not bypass validation,
    /// duplicate prevention or pending-command presentation.
    public func makeExternallyApprovedCommandExecutor() -> AICommandExecutor {
        { [weak self] command, deviceID in
            guard let self else {
                throw HomeCoreError.deviceUnavailable("HomeStore command pipeline is no longer available")
            }
            return try await self.executeExternallyApprovedCommand(command, on: deviceID)
        }
    }

    @discardableResult
    public func cancelSensitiveCommand(id: UUID) -> Bool {
        sensitiveCommandRequests.removeValue(forKey: id) != nil
    }

    public func clearCommandError(for key: PendingCommandKey) {
        commandErrors.removeValue(forKey: key)
    }

    private enum CommandSubmissionPreparation {
        case started(PendingCommand)
        case confirmationRequired(SensitiveCommandRequest)
        case duplicate(PendingCommand)
        case invalid(CommandErrorState, Error)
        case unavailable(CommandErrorState)

        var submissionOutcome: CommandSubmissionOutcome {
            switch self {
            case .started(let pending): return .started(pending)
            case .confirmationRequired(let request): return .confirmationRequired(request)
            case .duplicate(let pending): return .duplicate(pending)
            case .invalid(let error, _): return .invalid(error)
            case .unavailable(let error): return .unavailable(error)
            }
        }
    }

    private func submitPreparedCommand(
        _ command: DeviceCommand,
        on deviceID: DeviceID,
        requiresSensitiveConfirmation: Bool
    ) -> CommandSubmissionOutcome {
        let preparation = prepareCommandSubmission(
            command,
            on: deviceID,
            requiresSensitiveConfirmation: requiresSensitiveConfirmation
        )
        if case .started(let pending) = preparation {
            startExecutionTasks(for: pending)
        }
        return preparation.submissionOutcome
    }

    private func prepareCommandSubmission(
        _ command: DeviceCommand,
        on deviceID: DeviceID,
        requiresSensitiveConfirmation: Bool
    ) -> CommandSubmissionPreparation {
        let key = PendingCommandKey(deviceID: deviceID, control: command.capabilityKind)
        if let existing = pendingCommands[key] {
            return .duplicate(existing)
        }

        guard let device = devices.first(where: { $0.id == deviceID }),
              DeviceAvailability.resolve(
                  device: device,
                  adapterHealth: adapterHealth[device.integrationID]
              ).canControl else {
            let error = makeCommandError(
                key: key,
                command: command,
                kind: .deviceUnavailable,
                action: .checkDeviceOrIntegration
            )
            commandErrors[key] = error
            return .unavailable(error)
        }

        do {
            try device.validate(command)
        } catch {
            let validationError = makeValidationError(key: key, command: command, error: error)
            commandErrors[key] = validationError
            return .invalid(validationError, error)
        }

        if command.sensitivity == .sensitive && requiresSensitiveConfirmation {
            // Keep at most one confirmation per logical device control. A changed
            // value replaces the stale proposal rather than executing both.
            if let existing = sensitiveCommandRequests.values.first(where: { $0.key == key }) {
                sensitiveCommandRequests.removeValue(forKey: existing.id)
                if existing.command == command {
                    sensitiveCommandRequests[existing.id] = existing
                    return .confirmationRequired(existing)
                }
            }
            let request = SensitiveCommandRequest(key: key, command: command)
            sensitiveCommandRequests[request.id] = request
            return .confirmationRequired(request)
        }

        let now = Date()
        let pending = PendingCommand(
            key: key,
            command: command,
            startedAt: now,
            timeoutAt: now.addingTimeInterval(pendingTimeout)
        )
        pendingCommands[key] = pending
        commandErrors.removeValue(forKey: key)
        return .started(pending)
    }

    /// Starts the bounded timeout and backend execution for one prepared pending
    /// command. Ordinary submissions discard the returned task; externally approved
    /// callers await it so they can return the backend `CommandResult` without
    /// starting a second execution.
    @discardableResult
    private func startExecutionTasks(for pending: PendingCommand) -> Task<CommandResult, Error> {
        let key = pending.key
        executionTasks[key]?.cancel()
        timeoutTasks[key]?.cancel()

        let executionTask = makeExecutionTask(for: pending)
        executionTasks[key] = executionTask
        scheduleTimeoutTask(for: pending)
        return executionTask
    }

    private func makeExecutionTask(for pending: PendingCommand) -> Task<CommandResult, Error> {
        let key = pending.key
        let controller = self.controller
        return Task { [weak self, controller] in
            do {
                let result = try await controller.execute(pending.command, on: pending.deviceID)
                guard !Task.isCancelled else { return result }
                await self?.handleExecutionResult(result, pendingID: pending.id, key: key)
                return result
            } catch {
                guard !Task.isCancelled else { throw error }
                await self?.handleExecutionFailure(error, pendingID: pending.id, key: key)
                throw error
            }
        }
    }

    private func scheduleTimeoutTask(for pending: PendingCommand) {
        let key = pending.key
        let timeout = pendingTimeout
        timeoutTasks[key] = Task { [weak self] in
            if timeout > 0 {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            await self?.handlePendingTimeout(pendingID: pending.id, key: key)
        }
    }

    private func waitForExecutionResult(_ task: Task<CommandResult, Error>) async throws -> CommandResult {
        // Once approval has started a backend write, cancellation of the caller's
        // await must not cancel that write's bookkeeping. The command may already
        // have reached the device; letting the execution task finish allows the
        // normal refresh/confirmation/timeout pipeline to reconcile the truth.
        try await task.value
    }

    private func handleExecutionResult(_ result: CommandResult, pendingID: UUID, key: PendingCommandKey) async {
        executionTasks.removeValue(forKey: key)
        guard let pending = pendingCommands[key], pending.id == pendingID else { return }

        if result.status == .rejected {
            finishPendingWithError(
                pending,
                kind: .rejected,
                action: .checkDeviceOrIntegration,
                cancelExecution: false
            )
            return
        }

        // Command completion is itself a relevant invalidation. Refresh the published
        // snapshots before considering the pending overlay complete so the UI never
        // transiently falls back to an older confirmed state merely because the
        // coalesced event task is still within its window. Mark execution as finished
        // first: before this point a matching snapshot may simply be unchanged
        // pre-command state, not confirmation of the write.
        executionFinishedPendingKeys.insert(key)
        if result.status == .completed && result.refreshPerformed {
            verifiedCompletionPendingKeys.insert(key)
        }
        await refreshSnapshotsNow()
        guard let currentPending = pendingCommands[key], currentPending.id == pendingID else { return }

        // Future command kinds might not have a canonical state expectation. A
        // completed result is the strongest backend confirmation available for those;
        // accepted means the write is still incomplete and remains pending until a
        // snapshot or the bounded timeout resolves it.
        if result.status == .completed && CommandStateExpectation.forCommand(currentPending.command) == nil {
            completePendingSuccessfully(currentPending)
        }
    }

    private func handleExecutionFailure(_ error: Error, pendingID: UUID, key: PendingCommandKey) async {
        executionTasks.removeValue(forKey: key)
        guard let pending = pendingCommands[key], pending.id == pendingID else { return }

        if let validationError = error as? CommandValidationError {
            let kind: CommandFailureKind
            let action: CommandFailureAction
            switch validationError {
            case .unsupportedCapability:
                kind = .unsupportedCapability
                action = .adjustCommand
            case .invalidValue:
                kind = .invalidValue
                action = .adjustCommand
            }
            finishPendingWithError(pending, kind: kind, action: action, detail: String(describing: validationError), cancelExecution: false)
            return
        }

        if case HomeCoreError.deviceUnavailable = error {
            finishPendingWithError(pending, kind: .deviceUnavailable, action: .checkDeviceOrIntegration, cancelExecution: false)
        } else {
            finishPendingWithError(pending, kind: .failed, action: .tryAgain, cancelExecution: false)
        }
    }

    private func handlePendingTimeout(pendingID: UUID, key: PendingCommandKey) async {
        timeoutTasks.removeValue(forKey: key)
        guard let pending = pendingCommands[key], pending.id == pendingID else { return }

        // Give the authoritative cache one final chance before declaring timeout;
        // the coalesced snapshot task may legitimately be a fraction behind. If that
        // refresh confirms the write, reconciliation removes the pending entry here.
        await refreshSnapshotsNow()
        guard pendingCommands[key]?.id == pendingID else { return }

        if !devices.contains(where: { $0.id == pending.deviceID }) {
            finishPendingWithError(
                pending,
                kind: .deviceUnavailable,
                action: .checkDeviceOrIntegration,
                cancelExecution: true
            )
        } else {
            finishPendingWithError(
                pending,
                kind: .timedOut,
                action: .verifyDeviceState,
                cancelExecution: true
            )
        }
    }

    private func reconcilePendingCommandsWithSnapshots() {
        for pending in Array(pendingCommands.values) {
            guard let device = devices.first(where: { $0.id == pending.deviceID }) else {
                finishPendingWithError(
                    pending,
                    kind: .deviceUnavailable,
                    action: .checkDeviceOrIntegration,
                    cancelExecution: true
                )
                continue
            }
            // A matching value in a cache entry last updated before submission is
            // only pre-command state. Confirmation normally requires both a finished
            // backend execution and an authoritative state snapshot timestamped after
            // the command was submitted. A completed adapter result with
            // `refreshPerformed` is the backend's explicit claim that it re-read
            // state after the write; accepting it avoids false timeout errors for
            // verified no-op writes on adapters that preserve `updatedAt` when the
            // semantic state is unchanged.
            let stateIsPostCommand = device.state.updatedAt.timeIntervalSinceReferenceDate
                >= pending.startedAt.timeIntervalSinceReferenceDate
            let hasVerifiedCompletion = verifiedCompletionPendingKeys.contains(pending.key)
            if executionFinishedPendingKeys.contains(pending.key),
               stateIsPostCommand || hasVerifiedCompletion,
               commandIsConfirmedByDevice(pending.command, device: device) {
                completePendingSuccessfully(pending)
            }
        }
    }

    private func completePendingSuccessfully(_ pending: PendingCommand) {
        guard pendingCommands[pending.key]?.id == pending.id else { return }
        pendingCommands.removeValue(forKey: pending.key)
        timeoutTasks.removeValue(forKey: pending.key)?.cancel()
        executionFinishedPendingKeys.remove(pending.key)
        verifiedCompletionPendingKeys.remove(pending.key)
        commandErrors.removeValue(forKey: pending.key)
    }

    private func finishPendingWithError(
        _ pending: PendingCommand,
        kind: CommandFailureKind,
        action: CommandFailureAction,
        detail: String? = nil,
        cancelExecution: Bool
    ) {
        guard pendingCommands[pending.key]?.id == pending.id else { return }
        pendingCommands.removeValue(forKey: pending.key)
        timeoutTasks.removeValue(forKey: pending.key)?.cancel()
        executionFinishedPendingKeys.remove(pending.key)
        verifiedCompletionPendingKeys.remove(pending.key)
        if let executionTask = executionTasks.removeValue(forKey: pending.key), cancelExecution {
            executionTask.cancel()
        }
        commandErrors[pending.key] = makeCommandError(
            key: pending.key,
            command: pending.command,
            kind: kind,
            action: action,
            detail: detail
        )
    }

    private func makeValidationError(key: PendingCommandKey, command: DeviceCommand, error: Error) -> CommandErrorState {
        if let validationError = error as? CommandValidationError {
            switch validationError {
            case .unsupportedCapability:
                return makeCommandError(
                    key: key,
                    command: command,
                    kind: .unsupportedCapability,
                    action: .adjustCommand,
                    detail: String(describing: validationError)
                )
            case .invalidValue:
                return makeCommandError(
                    key: key,
                    command: command,
                    kind: .invalidValue,
                    action: .adjustCommand,
                    detail: String(describing: validationError)
                )
            }
        }
        return makeCommandError(key: key, command: command, kind: .invalidValue, action: .adjustCommand)
    }

    private func makeCommandError(
        key: PendingCommandKey,
        command: DeviceCommand,
        kind: CommandFailureKind,
        action: CommandFailureAction,
        detail: String? = nil
    ) -> CommandErrorState {
        CommandErrorState(key: key, command: command, kind: kind, action: action, detail: detail)
    }
}
