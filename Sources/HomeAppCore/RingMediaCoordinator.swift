import Combine
import Foundation
import HomeCore

private struct DisabledRingMediaBackend: RingMediaBackend {
    func snapshot(deviceID: DeviceID) async throws -> Data {
        throw RingMediaFailure.unsupported
    }

    func eventHistory(deviceID: DeviceID, limit: Int) async throws -> [RingEventRecord] {
        throw RingMediaFailure.unsupported
    }

    func recordingURL(deviceID: DeviceID, dingID: String) async throws -> URL {
        throw RingMediaFailure.unsupported
    }
}

/// Observable per-device snapshot state. A cached image is deliberately kept
/// alongside a failed refresh so the UI can keep showing the earlier real
/// snapshot while saying clearly that it may be stale.
public struct RingSnapshotMediaState: Equatable, Sendable {
    public var image: RingSnapshotImage?
    public var isLoading: Bool
    public var failure: RingMediaFailure?
    public var lastFailureAt: Date?

    public init(
        image: RingSnapshotImage? = nil,
        isLoading: Bool = false,
        failure: RingMediaFailure? = nil,
        lastFailureAt: Date? = nil
    ) {
        self.image = image
        self.isLoading = isLoading
        self.failure = failure
        self.lastFailureAt = lastFailureAt
    }
}

public struct RingEventHistoryState: Equatable, Sendable {
    public var history: RingEventHistory?
    public var isLoading: Bool
    public var failure: RingMediaFailure?
    public var lastFailureAt: Date?

    public init(
        history: RingEventHistory? = nil,
        isLoading: Bool = false,
        failure: RingMediaFailure? = nil,
        lastFailureAt: Date? = nil
    ) {
        self.history = history
        self.isLoading = isLoading
        self.failure = failure
        self.lastFailureAt = lastFailureAt
    }
}

public struct RingRecordingPreparationState: Equatable, Sendable {
    public var isLoading: Bool
    public var failure: RingMediaFailure?

    public init(isLoading: Bool = false, failure: RingMediaFailure? = nil) {
        self.isLoading = isLoading
        self.failure = failure
    }
}

/// Narrow main-actor Ring media coordinator. It is the only object views need
/// for media lifecycle: view appearance registers demand, disappearance
/// cancels unused in-flight work, and the service owns bounded deduplicated
/// network/cache work. There are no timers or polling loops here.
@MainActor
public final class RingMediaCoordinator: ObservableObject {
    public struct Configuration: Sendable {
        public var isEnabled: Bool
        /// Decode size for the detail view's larger still.
        public var maximumSnapshotPixelSize: Int
        /// Smaller decode size for dashboard tiles so 3 cameras do not hold
        /// three full-size bitmaps on a 2 GB iPad mini 4.
        public var tileMaximumSnapshotPixelSize: Int
        /// Single staggered refresh tick for the visible camera tiles.
        public var snapshotRefreshTickInterval: TimeInterval
        public var snapshotReuseInterval: TimeInterval
        public var snapshotFailureRetryInterval: TimeInterval
        public var historyLimit: Int
        public var historyReuseInterval: TimeInterval
        public var historyFailureRetryInterval: TimeInterval
        /// Byte cap for decoded images retained only as stale evidence after a
        /// failed refresh once their last view consumer has disappeared. This is
        /// deliberately separate from the service cache: failure truth may use a
        /// small amount of memory, but it cannot bypass the memory bound merely
        /// because many cameras have left the screen.
        public var maximumRetainedFailedSnapshotBytes: Int
        public var dateProvider: @Sendable () -> Date

        public init(
            isEnabled: Bool = true,
            maximumSnapshotPixelSize: Int = 1024,
            tileMaximumSnapshotPixelSize: Int = 384,
            snapshotRefreshTickInterval: TimeInterval = 15,
            snapshotReuseInterval: TimeInterval = 120,
            snapshotFailureRetryInterval: TimeInterval = 60,
            historyLimit: Int = 8,
            historyReuseInterval: TimeInterval = 30,
            historyFailureRetryInterval: TimeInterval = 30,
            maximumRetainedFailedSnapshotBytes: Int = 8 * 1024 * 1024,
            dateProvider: @escaping @Sendable () -> Date = Date.init
        ) {
            self.isEnabled = isEnabled
            self.maximumSnapshotPixelSize = maximumSnapshotPixelSize
            self.tileMaximumSnapshotPixelSize = tileMaximumSnapshotPixelSize
            self.snapshotRefreshTickInterval = snapshotRefreshTickInterval
            self.snapshotReuseInterval = snapshotReuseInterval
            self.snapshotFailureRetryInterval = snapshotFailureRetryInterval
            self.historyLimit = historyLimit
            self.historyReuseInterval = historyReuseInterval
            self.historyFailureRetryInterval = historyFailureRetryInterval
            self.maximumRetainedFailedSnapshotBytes = maximumRetainedFailedSnapshotBytes
            self.dateProvider = dateProvider
        }
    }

    private enum SnapshotConsumer: Hashable {
        case tile
        case detail
    }

    @Published private var snapshotStatesByDeviceID: [DeviceID: RingSnapshotMediaState] = [:]
    @Published private var historyStatesByDeviceID: [DeviceID: RingEventHistoryState] = [:]
    @Published private var recordingStatesByDingID: [String: RingRecordingPreparationState] = [:]
    /// Advanced by the single refresh scheduler so age captions stay current
    /// without any per-second timer.
    @Published public private(set) var schedulerNow: Date = Date()

    public let isEnabled: Bool

    private let service: RingMediaService
    private let configuration: Configuration

    private var snapshotConsumers: [DeviceID: [SnapshotConsumer: Int]] = [:]
    private var snapshotTasks: [DeviceID: Task<Void, Never>] = [:]
    private var snapshotGenerations: [DeviceID: UInt64] = [:]
    private var snapshotFailureBackoffs: [DeviceID: (failure: RingMediaFailure, at: Date)] = [:]
    private var invisibleFailedSnapshotBytesByDeviceID: [DeviceID: Int] = [:]
    private var invisibleFailedSnapshotOrder: [DeviceID] = []
    private var invisibleFailedSnapshotBytes = 0

    private var historyConsumers: Set<DeviceID> = []
    private var historyTasks: [DeviceID: Task<Void, Never>] = [:]
    private var historyGenerations: [DeviceID: UInt64] = [:]
    private var historyFailureBackoffs: [DeviceID: (failure: RingMediaFailure, at: Date)] = [:]

    private var recordingTasks: [String: Task<URL, Error>] = [:]
    private var recordingGenerations: [String: UInt64] = [:]
    private var recordingDeviceIDs: [String: DeviceID] = [:]
    private var explicitIntegrationKinds: [DeviceID: IntegrationKind] = [:]
    private var knownDevices: [DeviceID: Device] = [:]
    private var schedulerTask: Task<Void, Never>?
    private var schedulerCursor = 0
    private var isSceneActive = true
    private var isAmbientActive = false
    private var liveViewDeviceID: DeviceID?

    public init(service: RingMediaService, configuration: Configuration = Configuration()) {
        self.service = service
        self.configuration = configuration
        self.isEnabled = configuration.isEnabled
    }

    /// A disabled coordinator is used by read-only sample UI. It performs no
    /// adapter/media work and therefore cannot invent fake sample media.
    public static func disabled() -> RingMediaCoordinator {
        RingMediaCoordinator(
            service: RingMediaService(backend: DisabledRingMediaBackend()),
            configuration: Configuration(isEnabled: false)
        )
    }

    public func snapshotState(for deviceID: DeviceID) -> RingSnapshotMediaState {
        snapshotStatesByDeviceID[deviceID] ?? RingSnapshotMediaState()
    }

    public func historyState(for deviceID: DeviceID) -> RingEventHistoryState {
        historyStatesByDeviceID[deviceID] ?? RingEventHistoryState()
    }

    public func recordingPreparationState(for dingID: String) -> RingRecordingPreparationState {
        recordingStatesByDingID[dingID] ?? RingRecordingPreparationState()
    }

    public func cameraTileAppeared(device: Device, integrationKind: IntegrationKind? = nil) {
        registerExplicitIntegrationKind(integrationKind, for: device.id)
        knownDevices[device.id] = device
        guard isEnabled, supportsSnapshot(device: device) else { return }
        removeInvisibleFailedSnapshotRetention(deviceID: device.id)
        var consumers = snapshotConsumers[device.id] ?? [:]
        consumers[.tile, default: 0] += 1
        snapshotConsumers[device.id] = consumers
        ensureSnapshot(deviceID: device.id, pixelSize: configuration.tileMaximumSnapshotPixelSize, forceRefresh: false)
        startSchedulerIfNeeded()
    }

    public func cameraTileDisappeared(deviceID: DeviceID) {
        releaseSnapshotConsumer(.tile, deviceID: deviceID)
        stopSchedulerIfUnused()
    }

    public func detailAppeared(device: Device, integrationKind: IntegrationKind? = nil) {
        registerExplicitIntegrationKind(integrationKind, for: device.id)
        knownDevices[device.id] = device
        guard isEnabled else { return }
        if supportsSnapshot(device: device) {
            removeInvisibleFailedSnapshotRetention(deviceID: device.id)
            var consumers = snapshotConsumers[device.id] ?? [:]
            consumers[.detail, default: 0] += 1
            snapshotConsumers[device.id] = consumers
            ensureSnapshot(deviceID: device.id, pixelSize: configuration.maximumSnapshotPixelSize, forceRefresh: false)
        }
        if supportsEventHistory(device: device) {
            historyConsumers.insert(device.id)
            ensureHistory(deviceID: device.id, forceRefresh: false)
        }
        startSchedulerIfNeeded()
    }

    public func detailDisappeared(deviceID: DeviceID) {
        releaseSnapshotConsumer(.detail, deviceID: deviceID)
        if historyConsumers.remove(deviceID) != nil {
            cancelHistoryLoad(deviceID: deviceID)
        }
        cancelRecordingPreparations()
        stopSchedulerIfUnused()
    }

    public func refreshSnapshot(device: Device) {
        guard isEnabled, supportsSnapshot(device: device) else { return }
        knownDevices[device.id] = device
        let pixelSize = snapshotConsumers[device.id]?[.detail] ?? 0 > 0
            ? configuration.maximumSnapshotPixelSize
            : configuration.tileMaximumSnapshotPixelSize
        ensureSnapshot(deviceID: device.id, pixelSize: pixelSize, forceRefresh: true)
    }

    // MARK: - Single staggered refresh scheduler

    /// The one scheduler for the three visible camera tiles. It refreshes at
    /// most one due camera per tick, so bursts never overlap, and it pauses
    /// while the app is in the background, while the ambient kiosk display is
    /// up, and while any camera uses the live-view stream.
    public func setSceneActive(_ active: Bool) {
        guard isSceneActive != active else { return }
        isSceneActive = active
        if active {
            startSchedulerIfNeeded()
        } else {
            stopScheduler()
        }
    }

    public func setAmbientDisplayActive(_ active: Bool) {
        guard isAmbientActive != active else { return }
        isAmbientActive = active
        if active {
            stopScheduler()
        } else {
            startSchedulerIfNeeded()
        }
    }

    public func setLiveViewDevice(_ deviceID: DeviceID?) {
        guard liveViewDeviceID != deviceID else { return }
        liveViewDeviceID = deviceID
        if deviceID == nil {
            startSchedulerIfNeeded()
        } else {
            stopScheduler()
        }
    }

    /// Age of the newest snapshot HOMEos actually holds, in seconds.
    public func snapshotAge(for deviceID: DeviceID) -> TimeInterval? {
        guard let image = snapshotState(for: deviceID).image else { return nil }
        let age = configuration.dateProvider().timeIntervalSince(image.fetchedAt)
        return age >= 0 ? age : 0
    }

    private var shouldScheduleSnapshots: Bool {
        isEnabled && isSceneActive && !isAmbientActive && liveViewDeviceID == nil && !snapshotConsumers.isEmpty
    }

    private func startSchedulerIfNeeded() {
        guard shouldScheduleSnapshots, schedulerTask == nil else { return }
        let tick = max(configuration.snapshotRefreshTickInterval, 1)
        schedulerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(tick * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.schedulerTick()
            }
        }
    }

    private func stopSchedulerIfUnused() {
        if !shouldScheduleSnapshots { stopScheduler() }
    }

    private func stopScheduler() {
        schedulerTask?.cancel()
        schedulerTask = nil
    }

    private func schedulerTick() {
        schedulerNow = configuration.dateProvider()
        guard shouldScheduleSnapshots else {
            stopScheduler()
            return
        }
        let candidates = snapshotConsumers.keys.sorted { $0.rawValue < $1.rawValue }
        guard !candidates.isEmpty else { return }
        // Rotate the starting point so the same camera is never refreshed
        // first on every tick.
        let start = schedulerCursor % candidates.count
        let ordered = candidates[start...] + candidates[..<start]
        schedulerCursor = (start + 1) % candidates.count
        for deviceID in ordered {
            guard snapshotTasks[deviceID] == nil else { continue }
            let state = snapshotStatesByDeviceID[deviceID] ?? RingSnapshotMediaState()
            let now = schedulerNow
            if let image = state.image, isReusable(image.fetchedAt, now: now, interval: configuration.snapshotReuseInterval) {
                continue
            }
            if let failure = state.failure, let failedAt = state.lastFailureAt,
               shouldSuppressFailureRetry(
                   failure: failure,
                   failedAt: failedAt,
                   now: now,
                   defaultInterval: configuration.snapshotFailureRetryInterval,
                   forceRefresh: false
               ) {
                continue
            }
            let pixelSize = snapshotConsumers[deviceID]?[.detail] ?? 0 > 0
                ? configuration.maximumSnapshotPixelSize
                : configuration.tileMaximumSnapshotPixelSize
            ensureSnapshot(deviceID: deviceID, pixelSize: pixelSize, forceRefresh: false)
            return
        }
    }

    public func refreshHistory(device: Device) {
        guard isEnabled, supportsEventHistory(device: device) else { return }
        ensureHistory(deviceID: device.id, forceRefresh: true)
    }

    /// Start or join one recording-URL request for an event. The returned task
    /// yields the URL exactly once to its playback owner; the URL itself is
    /// never stored in published state or logged. Reusing an existing task
    /// prevents duplicate signed-url requests from rapid double taps.
    @discardableResult
    public func prepareRecording(deviceID: DeviceID, dingID: String) -> Task<URL, Error> {
        if let existing = recordingTasks[dingID] { return existing }

        let generation = nextRecordingGeneration(for: dingID)
        recordingDeviceIDs[dingID] = deviceID
        recordingStatesByDingID[dingID] = RingRecordingPreparationState(isLoading: true, failure: nil)
        let service = self.service
        let task = Task<URL, Error>(priority: .userInitiated) { [weak self] in
            do {
                let url = try await service.recordingURL(deviceID: deviceID, dingID: dingID)
                self?.recordingPreparationFinished(dingID: dingID, generation: generation, failure: nil)
                return url
            } catch {
                let failure = RingMediaErrorMapper.map(error)
                self?.recordingPreparationFinished(dingID: dingID, generation: generation, failure: failure)
                throw failure
            }
        }
        recordingTasks[dingID] = task
        return task
    }

    /// Cancel one unused recording-URL request without turning user-initiated
    /// cancellation into failure copy. Generations prevent a late completion
    /// from resurrecting state or handing stale state to a newer request.
    public func cancelRecordingPreparation(deviceID: DeviceID, dingID: String) {
        if let recordedDeviceID = recordingDeviceIDs[dingID], recordedDeviceID != deviceID {
            return
        }
        guard recordingTasks[dingID] != nil || recordingStatesByDingID[dingID]?.isLoading == true else { return }
        _ = nextRecordingGeneration(for: dingID)
        recordingTasks.removeValue(forKey: dingID)?.cancel()
        recordingDeviceIDs.removeValue(forKey: dingID)
        recordingStatesByDingID.removeValue(forKey: dingID)
    }

    public func cancelRecordingPreparations() {
        for dingID in Set(recordingTasks.keys).union(recordingStatesByDingID.keys) {
            _ = nextRecordingGeneration(for: dingID)
        }
        for task in recordingTasks.values { task.cancel() }
        recordingTasks.removeAll()
        recordingDeviceIDs.removeAll()
        recordingStatesByDingID.removeAll()
    }

    /// App-background invalidation: cancel coordinator/service work and drop
    /// memory-only bitmaps/history. Visible consumer registrations are kept so
    /// `resumeVisibleMedia()` can deliberately restart demand after foreground;
    /// there is still no timer or hidden polling loop.
    public func clearInMemoryMedia() async {
        stopScheduler()
        for deviceID in Array(snapshotTasks.keys) {
            cancelSnapshotLoad(deviceID: deviceID)
        }
        for deviceID in Array(historyTasks.keys) {
            cancelHistoryLoad(deviceID: deviceID)
        }
        cancelRecordingPreparations()
        snapshotStatesByDeviceID.removeAll()
        historyStatesByDeviceID.removeAll()
        recordingStatesByDingID.removeAll()
        invisibleFailedSnapshotBytesByDeviceID.removeAll()
        invisibleFailedSnapshotOrder.removeAll()
        invisibleFailedSnapshotBytes = 0
        await service.clearInMemoryMedia()
    }

    /// Restart only media that still has a visible tile/detail consumer. This
    /// is an explicit foreground lifecycle action, not a periodic refresh.
    public func resumeVisibleMedia() {
        isSceneActive = true
        for deviceID in snapshotConsumers.keys {
            let pixelSize = snapshotConsumers[deviceID]?[.detail] ?? 0 > 0
                ? configuration.maximumSnapshotPixelSize
                : configuration.tileMaximumSnapshotPixelSize
            ensureSnapshot(deviceID: deviceID, pixelSize: pixelSize, forceRefresh: false)
        }
        for deviceID in historyConsumers {
            ensureHistory(deviceID: deviceID, forceRefresh: false)
        }
        startSchedulerIfNeeded()
    }

    /// UIKit memory warning: drop compressed source bytes, cached history and
    /// every decoded bitmap that is not currently on screen. Visible camera
    /// tiles keep their thumbnails; hidden ones are evicted and refresh lazily.
    public func handleMemoryWarning() {
        let visible = Set(snapshotConsumers.keys)
        for (deviceID, var state) in snapshotStatesByDeviceID where !visible.contains(deviceID) {
            state.image = nil
            snapshotStatesByDeviceID[deviceID] = state
        }
        invisibleFailedSnapshotBytesByDeviceID.removeAll()
        invisibleFailedSnapshotOrder.removeAll()
        invisibleFailedSnapshotBytes = 0
        for deviceID in historyStatesByDeviceID.keys {
            historyStatesByDeviceID[deviceID]?.history = nil
        }
        Task { [service] in
            await service.handleMemoryWarning(keepingThumbnailDeviceIDs: visible)
        }
    }

    private func registerExplicitIntegrationKind(_ integrationKind: IntegrationKind?, for deviceID: DeviceID) {
        guard let integrationKind else { return }
        explicitIntegrationKinds[deviceID] = integrationKind
    }

    private func supportsSnapshot(device: Device) -> Bool {
        RingMediaEligibility.supportsSnapshot(
            device: device,
            explicitIntegrationKind: explicitIntegrationKinds[device.id]
        )
    }

    private func supportsEventHistory(device: Device) -> Bool {
        RingMediaEligibility.supportsEventHistory(
            device: device,
            explicitIntegrationKind: explicitIntegrationKinds[device.id]
        )
    }

    private func releaseSnapshotConsumer(_ consumer: SnapshotConsumer, deviceID: DeviceID) {
        guard var consumers = snapshotConsumers[deviceID], let count = consumers[consumer], count > 0 else { return }
        if count == 1 {
            consumers.removeValue(forKey: consumer)
        } else {
            consumers[consumer] = count - 1
        }
        if consumers.isEmpty {
            snapshotConsumers.removeValue(forKey: deviceID)
            cancelSnapshotLoad(deviceID: deviceID)
            // Invisible view state must not routinely keep large bitmaps alive
            // beyond the bounded service cache. A failed refresh may keep its
            // earlier image as stale evidence, but only inside an explicit small
            // byte budget shared by all invisible failed cameras.
            if var state = snapshotStatesByDeviceID[deviceID] {
                if state.failure == nil {
                    state.image = nil
                    removeInvisibleFailedSnapshotRetention(deviceID: deviceID)
                } else {
                    retainInvisibleFailedSnapshotImage(deviceID: deviceID, state: &state)
                }
                state.isLoading = false
                snapshotStatesByDeviceID[deviceID] = state
            }
        } else {
            snapshotConsumers[deviceID] = consumers
        }
    }

    private func retainInvisibleFailedSnapshotImage(deviceID: DeviceID, state: inout RingSnapshotMediaState) {
        removeInvisibleFailedSnapshotRetention(deviceID: deviceID)
        guard let image = state.image else { return }

        let byteCost = image.decodedByteCost
        let maximumBytes = max(0, configuration.maximumRetainedFailedSnapshotBytes)
        guard byteCost <= maximumBytes else {
            // One oversized decode is never admitted to the invisible-failure
            // budget, just as oversized entries are refused by the service LRU.
            state.image = nil
            return
        }

        invisibleFailedSnapshotBytesByDeviceID[deviceID] = byteCost
        invisibleFailedSnapshotOrder.append(deviceID)
        invisibleFailedSnapshotBytes += byteCost

        while invisibleFailedSnapshotBytes > maximumBytes,
              let oldest = invisibleFailedSnapshotOrder.first(where: { $0 != deviceID }) {
            evictInvisibleFailedSnapshotImage(deviceID: oldest)
        }
    }

    private func removeInvisibleFailedSnapshotRetention(deviceID: DeviceID) {
        guard let byteCost = invisibleFailedSnapshotBytesByDeviceID.removeValue(forKey: deviceID) else {
            invisibleFailedSnapshotOrder.removeAll { $0 == deviceID }
            return
        }
        invisibleFailedSnapshotBytes -= byteCost
        invisibleFailedSnapshotOrder.removeAll { $0 == deviceID }
    }

    private func evictInvisibleFailedSnapshotImage(deviceID: DeviceID) {
        removeInvisibleFailedSnapshotRetention(deviceID: deviceID)
        guard var state = snapshotStatesByDeviceID[deviceID] else { return }
        state.image = nil
        snapshotStatesByDeviceID[deviceID] = state
    }

    private func ensureSnapshot(deviceID: DeviceID, pixelSize: Int, forceRefresh: Bool) {
        guard isEnabled, snapshotTasks[deviceID] == nil else { return }
        let now = configuration.dateProvider()
        let existing = snapshotStatesByDeviceID[deviceID] ?? RingSnapshotMediaState()
        if !forceRefresh,
           let image = existing.image,
           image.maxPixelSize >= pixelSize,
           isReusable(image.fetchedAt, now: now, interval: configuration.snapshotReuseInterval) {
            return
        }
        let backoff = snapshotFailureBackoffs[deviceID]
        let failure = backoff?.failure ?? existing.failure
        if let failedAt = backoff?.at ?? existing.lastFailureAt, let failure,
           shouldSuppressFailureRetry(
               failure: failure,
               failedAt: failedAt,
               now: now,
               defaultInterval: configuration.snapshotFailureRetryInterval,
               forceRefresh: forceRefresh
           ) {
            var suppressedState = existing
            suppressedState.isLoading = false
            suppressedState.failure = failure
            suppressedState.lastFailureAt = failedAt
            snapshotStatesByDeviceID[deviceID] = suppressedState
            return
        }

        let generation = (snapshotGenerations[deviceID] ?? 0) + 1
        snapshotGenerations[deviceID] = generation
        var loadingState = existing
        loadingState.isLoading = true
        // Keep any prior failure visible while a new attempt is in flight. If
        // that attempt is cancelled by disappearance/backgrounding, the last
        // completed-attempt truth is not erased.
        snapshotStatesByDeviceID[deviceID] = loadingState

        let service = self.service
        let task = Task { [weak self] in
            do {
                let image = try await service.snapshot(
                    deviceID: deviceID,
                    maxPixelSize: pixelSize,
                    forceRefresh: forceRefresh
                )
                self?.snapshotLoadFinished(deviceID: deviceID, generation: generation, image: image)
            } catch {
                let failure = RingMediaErrorMapper.map(error)
                self?.snapshotLoadFailed(deviceID: deviceID, generation: generation, failure: failure)
            }
        }
        snapshotTasks[deviceID] = task
    }

    private func cancelSnapshotLoad(deviceID: DeviceID) {
        snapshotGenerations[deviceID] = (snapshotGenerations[deviceID] ?? 0) + 1
        snapshotTasks[deviceID]?.cancel()
        snapshotTasks.removeValue(forKey: deviceID)
        guard var state = snapshotStatesByDeviceID[deviceID] else { return }
        state.isLoading = false
        snapshotStatesByDeviceID[deviceID] = state
    }

    private func snapshotLoadFinished(deviceID: DeviceID, generation: UInt64, image: RingSnapshotImage) {
        guard snapshotGenerations[deviceID] == generation else { return }
        var state = snapshotStatesByDeviceID[deviceID] ?? RingSnapshotMediaState()
        state.image = image
        state.isLoading = false
        state.failure = nil
        state.lastFailureAt = nil
        snapshotStatesByDeviceID[deviceID] = state
        snapshotTasks.removeValue(forKey: deviceID)
        snapshotFailureBackoffs.removeValue(forKey: deviceID)
    }

    private func snapshotLoadFailed(deviceID: DeviceID, generation: UInt64, failure: RingMediaFailure) {
        guard snapshotGenerations[deviceID] == generation else { return }
        var state = snapshotStatesByDeviceID[deviceID] ?? RingSnapshotMediaState()
        state.isLoading = false
        if failure != .cancelled {
            let failedAt = configuration.dateProvider()
            state.failure = failure
            state.lastFailureAt = failedAt
            snapshotFailureBackoffs[deviceID] = (failure: failure, at: failedAt)
        }
        snapshotStatesByDeviceID[deviceID] = state
        snapshotTasks.removeValue(forKey: deviceID)
    }

    private func ensureHistory(deviceID: DeviceID, forceRefresh: Bool) {
        guard isEnabled, historyTasks[deviceID] == nil else { return }
        let now = configuration.dateProvider()
        let existing = historyStatesByDeviceID[deviceID] ?? RingEventHistoryState()
        if !forceRefresh,
           let history = existing.history,
           isReusable(history.fetchedAt, now: now, interval: configuration.historyReuseInterval) {
            return
        }
        let backoff = historyFailureBackoffs[deviceID]
        let failure = backoff?.failure ?? existing.failure
        if let failedAt = backoff?.at ?? existing.lastFailureAt, let failure,
           shouldSuppressFailureRetry(
               failure: failure,
               failedAt: failedAt,
               now: now,
               defaultInterval: configuration.historyFailureRetryInterval,
               forceRefresh: forceRefresh
           ) {
            var suppressedState = existing
            suppressedState.isLoading = false
            suppressedState.failure = failure
            suppressedState.lastFailureAt = failedAt
            historyStatesByDeviceID[deviceID] = suppressedState
            return
        }

        let generation = (historyGenerations[deviceID] ?? 0) + 1
        historyGenerations[deviceID] = generation
        var loadingState = existing
        loadingState.isLoading = true
        // As with snapshots, cancellation must not erase the last completed
        // history attempt's failure truth.
        historyStatesByDeviceID[deviceID] = loadingState

        let service = self.service
        let limit = configuration.historyLimit
        let task = Task { [weak self] in
            do {
                let history = try await service.eventHistory(
                    deviceID: deviceID,
                    limit: limit,
                    forceRefresh: forceRefresh
                )
                self?.historyLoadFinished(deviceID: deviceID, generation: generation, history: history)
            } catch {
                let failure = RingMediaErrorMapper.map(error)
                self?.historyLoadFailed(deviceID: deviceID, generation: generation, failure: failure)
            }
        }
        historyTasks[deviceID] = task
    }

    private func cancelHistoryLoad(deviceID: DeviceID) {
        historyGenerations[deviceID] = (historyGenerations[deviceID] ?? 0) + 1
        historyTasks[deviceID]?.cancel()
        historyTasks.removeValue(forKey: deviceID)
        guard var state = historyStatesByDeviceID[deviceID] else { return }
        state.isLoading = false
        historyStatesByDeviceID[deviceID] = state
    }

    private func historyLoadFinished(deviceID: DeviceID, generation: UInt64, history: RingEventHistory) {
        guard historyGenerations[deviceID] == generation else { return }
        var state = historyStatesByDeviceID[deviceID] ?? RingEventHistoryState()
        state.history = history
        state.isLoading = false
        state.failure = nil
        state.lastFailureAt = nil
        historyStatesByDeviceID[deviceID] = state
        historyTasks.removeValue(forKey: deviceID)
        historyFailureBackoffs.removeValue(forKey: deviceID)
    }

    private func historyLoadFailed(deviceID: DeviceID, generation: UInt64, failure: RingMediaFailure) {
        guard historyGenerations[deviceID] == generation else { return }
        var state = historyStatesByDeviceID[deviceID] ?? RingEventHistoryState()
        state.isLoading = false
        if failure != .cancelled {
            let failedAt = configuration.dateProvider()
            state.failure = failure
            state.lastFailureAt = failedAt
            historyFailureBackoffs[deviceID] = (failure: failure, at: failedAt)
        }
        historyStatesByDeviceID[deviceID] = state
        historyTasks.removeValue(forKey: deviceID)
    }

    private func nextRecordingGeneration(for dingID: String) -> UInt64 {
        let generation = (recordingGenerations[dingID] ?? 0) &+ 1
        recordingGenerations[dingID] = generation
        return generation
    }

    private func recordingPreparationFinished(dingID: String, generation: UInt64, failure: RingMediaFailure?) {
        guard recordingGenerations[dingID] == generation else {
            if recordingTasks[dingID] == nil {
                recordingGenerations.removeValue(forKey: dingID)
            }
            return
        }
        recordingTasks.removeValue(forKey: dingID)
        recordingDeviceIDs.removeValue(forKey: dingID)
        recordingGenerations.removeValue(forKey: dingID)
        if failure == nil || failure == .cancelled {
            recordingStatesByDingID.removeValue(forKey: dingID)
        } else {
            recordingStatesByDingID[dingID] = RingRecordingPreparationState(isLoading: false, failure: failure)
        }
    }

    /// Demand-triggered retries are throttled after every failure. An explicit
    /// user retry may re-check ordinary transient failures sooner, but a Ring
    /// rate limit is always honoured for its complete retry interval.
    private func shouldSuppressFailureRetry(
        failure: RingMediaFailure,
        failedAt: Date,
        now: Date,
        defaultInterval: TimeInterval,
        forceRefresh: Bool
    ) -> Bool {
        guard isReusable(failedAt, now: now, interval: retryInterval(for: failure, defaultInterval: defaultInterval)) else {
            return false
        }
        if case .rateLimited = failure { return true }
        return !forceRefresh
    }

    private func retryInterval(for failure: RingMediaFailure, defaultInterval: TimeInterval) -> TimeInterval {
        guard case .rateLimited(let retryAfterSeconds) = failure, let retryAfterSeconds else {
            return defaultInterval
        }
        return max(defaultInterval, TimeInterval(retryAfterSeconds))
    }

    private func isReusable(_ fetchedAt: Date, now: Date, interval: TimeInterval) -> Bool {
        let age = now.timeIntervalSince(fetchedAt)
        return age >= 0 && age < interval
    }
}
