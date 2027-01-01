import Foundation
import HomeCore
import ImageIO

/// ImageIO-based snapshot downsampling. ImageIO can scale while decoding, so
/// the full-resolution camera bitmap is not materialized merely to draw a tile
/// or detail-sized still.
enum RingSnapshotDecoder {
    static func decode(
        data: Data,
        deviceID: DeviceID,
        maxPixelSize: Int,
        fetchedAt: Date,
        sourceID: UUID
    ) -> RingSnapshotImage? {
        guard !data.isEmpty else { return nil }
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else { return nil }
        return RingSnapshotImage(
            deviceID: deviceID,
            image: image,
            maxPixelSize: maxPixelSize,
            fetchedAt: fetchedAt,
            sourceID: sourceID
        )
    }
}

/// Memory-bounded Ring media service. It owns the adapter-specific fetch
/// boundary, cache, deduplication, decode policy and structured error mapping.
/// It deliberately performs no polling and stores nothing on disk.
public actor RingMediaService {
    public struct Configuration: Sendable {
        public var maximumDecodedBytes: Int
        public var maximumDecodedEntries: Int
        public var maximumSourceBytes: Int
        public var maximumSourceEntries: Int
        public var snapshotReuseInterval: TimeInterval
        public var historyReuseInterval: TimeInterval
        public var maximumHistoryDevices: Int
        public var maximumHistoryEvents: Int
        public var dateProvider: @Sendable () -> Date

        public init(
            maximumDecodedBytes: Int = 32 * 1024 * 1024,
            maximumDecodedEntries: Int = 16,
            maximumSourceBytes: Int = 8 * 1024 * 1024,
            maximumSourceEntries: Int = 8,
            snapshotReuseInterval: TimeInterval = 120,
            historyReuseInterval: TimeInterval = 30,
            maximumHistoryDevices: Int = 12,
            maximumHistoryEvents: Int = 10,
            dateProvider: @escaping @Sendable () -> Date = Date.init
        ) {
            self.maximumDecodedBytes = maximumDecodedBytes
            self.maximumDecodedEntries = maximumDecodedEntries
            self.maximumSourceBytes = maximumSourceBytes
            self.maximumSourceEntries = maximumSourceEntries
            self.snapshotReuseInterval = snapshotReuseInterval
            self.historyReuseInterval = historyReuseInterval
            self.maximumHistoryDevices = maximumHistoryDevices
            self.maximumHistoryEvents = maximumHistoryEvents
            self.dateProvider = dateProvider
        }
    }

    private struct SharedSnapshotFetch {
        let id: UUID
        let task: Task<RingSnapshotSource, Error>
        var consumerIDs: Set<UUID>
    }

    private struct HistoryKey: Hashable {
        var deviceID: DeviceID
        var limit: Int
    }

    private struct SharedHistoryFetch {
        let id: UUID
        let task: Task<RingEventHistory, Error>
        var consumerIDs: Set<UUID>
    }

    private let backend: any RingMediaBackend
    private let configuration: Configuration
    private let cache: RingMediaCache

    private var snapshotFetches: [DeviceID: SharedSnapshotFetch] = [:]
    private var historyFetches: [HistoryKey: SharedHistoryFetch] = [:]
    private var histories: [DeviceID: RingEventHistory] = [:]
    private var historyOrder: [DeviceID] = []

    public init(backend: any RingMediaBackend, configuration: Configuration = Configuration()) {
        self.backend = backend
        self.configuration = configuration
        self.cache = RingMediaCache(configuration: RingMediaCache.Configuration(
            maximumDecodedBytes: configuration.maximumDecodedBytes,
            maximumDecodedEntries: configuration.maximumDecodedEntries,
            maximumSourceBytes: configuration.maximumSourceBytes,
            maximumSourceEntries: configuration.maximumSourceEntries
        ))
    }

    /// Fetch or reuse a decoded snapshot. `maxPixelSize` is clamped so an
    /// accidental caller cannot turn the media cache into a full-resolution
    /// image store on memory-constrained iPad hardware.
    public func snapshot(
        deviceID: DeviceID,
        maxPixelSize: Int = 1024,
        forceRefresh: Bool = false
    ) async throws -> RingSnapshotImage {
        try Task.checkCancellation()
        let normalizedPixelSize = min(max(maxPixelSize, 64), 2048)
        let now = configuration.dateProvider()

        if !forceRefresh,
           let cached = await cache.thumbnail(deviceID: deviceID, maxPixelSize: normalizedPixelSize),
           isReusable(cached.fetchedAt, now: now, interval: configuration.snapshotReuseInterval) {
            return cached
        }

        let source = try await snapshotSource(deviceID: deviceID, forceRefresh: forceRefresh)
        // Network completion does not make subsequent decode/cache work
        // unavoidable: a consumer that disappeared in the meantime must not
        // continue doing media work it no longer needs.
        try Task.checkCancellation()

        // Consumers that joined the same in-flight source fetch resume one at
        // a time on this actor. Re-checking the decoded cache here prevents a
        // tile/detail pair from decoding identical bytes twice while still
        // refusing to reuse a thumbnail from an older fetch.
        if let cached = await cache.thumbnail(deviceID: deviceID, maxPixelSize: normalizedPixelSize),
           cached.sourceID == source.id {
            return cached
        }

        guard let thumbnail = RingSnapshotDecoder.decode(
            data: source.data,
            deviceID: deviceID,
            maxPixelSize: normalizedPixelSize,
            fetchedAt: source.fetchedAt,
            sourceID: source.id
        ) else {
            throw RingMediaFailure.invalidMedia
        }
        try Task.checkCancellation()
        // Only bytes that produced a valid image are reusable. Caching malformed
        // source bytes first would let the short snapshot reuse window defeat
        // the coordinator's smaller invalid-media failure backoff.
        await cache.storeSource(source, deviceID: deviceID)
        await cache.storeThumbnail(thumbnail)
        return thumbnail
    }

    /// Fetch or briefly reuse delayed Ring cloud history. The helper is used
    /// only on detail appearance or explicit refresh; this cache prevents a
    /// view-appearance bounce from duplicating an in-flight or just-completed
    /// request. It is not a polling mechanism.
    public func eventHistory(
        deviceID: DeviceID,
        limit: Int = 8,
        forceRefresh: Bool = false
    ) async throws -> RingEventHistory {
        try Task.checkCancellation()
        let normalizedLimit = min(max(limit, 1), configuration.maximumHistoryEvents)
        let now = configuration.dateProvider()

        if !forceRefresh,
           let cached = histories[deviceID],
           isReusable(cached.fetchedAt, now: now, interval: configuration.historyReuseInterval) {
            touchHistory(deviceID)
            return cached
        }

        let key = HistoryKey(deviceID: deviceID, limit: normalizedLimit)
        let consumerID = UUID()
        let fetch: SharedHistoryFetch
        if var existing = historyFetches[key] {
            existing.consumerIDs.insert(consumerID)
            historyFetches[key] = existing
            fetch = existing
        } else {
            let backend = self.backend
            let dateProvider = configuration.dateProvider
            let task = Task<RingEventHistory, Error>(priority: .utility) {
                do {
                    let records = try await backend.eventHistory(deviceID: deviceID, limit: normalizedLimit)
                    try Task.checkCancellation()
                    return RingEventHistory(
                        deviceID: deviceID,
                        events: Array(records.prefix(normalizedLimit)),
                        limit: normalizedLimit,
                        fetchedAt: dateProvider()
                    )
                } catch {
                    if Task.isCancelled { throw RingMediaFailure.cancelled }
                    throw RingMediaErrorMapper.map(error)
                }
            }
            let created = SharedHistoryFetch(id: UUID(), task: task, consumerIDs: [consumerID])
            historyFetches[key] = created
            fetch = created
        }

        let result = try await awaitHistoryFetch(key: key, fetch: fetch, consumerID: consumerID)
        storeHistory(result)
        return result
    }

    /// Signed recording URLs are intentionally never cached or published.
    /// They are returned once to the playback owner and are not included in
    /// state, copy or diagnostics.
    public func recordingURL(deviceID: DeviceID, dingID: String) async throws -> URL {
        do {
            let url = try await backend.recordingURL(deviceID: deviceID, dingID: dingID)
            try Task.checkCancellation()
            return url
        } catch {
            if Task.isCancelled { throw RingMediaFailure.cancelled }
            throw RingMediaErrorMapper.map(error)
        }
    }

    /// Clear all memory-only media and cancel outstanding shared fetches. This
    /// is an explicit invalidation hook rather than a timer/polling mechanism.
    public func clearInMemoryMedia() async {
        for fetch in snapshotFetches.values { fetch.task.cancel() }
        snapshotFetches.removeAll()
        for fetch in historyFetches.values { fetch.task.cancel() }
        historyFetches.removeAll()
        histories.removeAll()
        historyOrder.removeAll()
        await cache.removeAll()
    }

    /// Evicts compressed sources, cached history and off-screen thumbnails on
    /// a UIKit memory warning. Visible tile thumbnails survive so the screen
    /// does not flicker; everything else refetches lazily when needed.
    public func handleMemoryWarning(keepingThumbnailDeviceIDs: Set<DeviceID>) async {
        histories.removeAll()
        historyOrder.removeAll()
        await cache.evictForMemoryWarning(keepingThumbnailDeviceIDs: keepingThumbnailDeviceIDs)
    }

    func cacheStatistics() async -> RingMediaCache.Statistics {
        await cache.statistics()
    }

    func cachedHistory(deviceID: DeviceID) -> RingEventHistory? {
        histories[deviceID]
    }

    private func snapshotSource(deviceID: DeviceID, forceRefresh: Bool) async throws -> RingSnapshotSource {
        try Task.checkCancellation()
        let now = configuration.dateProvider()
        if !forceRefresh,
           let cached = await cache.source(deviceID: deviceID),
           isReusable(cached.fetchedAt, now: now, interval: configuration.snapshotReuseInterval) {
            return cached
        }

        let consumerID = UUID()
        let fetch: SharedSnapshotFetch
        if var existing = snapshotFetches[deviceID] {
            // A force-refresh tap while a visible-demand fetch is in flight joins
            // the existing bounded request rather than making Ring do duplicate
            // work. Once it completes, its source is cached and a subsequent
            // explicit refresh can fetch again.
            existing.consumerIDs.insert(consumerID)
            snapshotFetches[deviceID] = existing
            fetch = existing
        } else {
            let backend = self.backend
            let dateProvider = configuration.dateProvider
            let task = Task<RingSnapshotSource, Error>(priority: .utility) {
                do {
                    let data = try await backend.snapshot(deviceID: deviceID)
                    try Task.checkCancellation()
                    guard !data.isEmpty else { throw RingMediaFailure.invalidMedia }
                    return RingSnapshotSource(data: data, fetchedAt: dateProvider())
                } catch {
                    if Task.isCancelled { throw RingMediaFailure.cancelled }
                    throw RingMediaErrorMapper.map(error)
                }
            }
            let created = SharedSnapshotFetch(id: UUID(), task: task, consumerIDs: [consumerID])
            snapshotFetches[deviceID] = created
            fetch = created
        }

        return try await awaitSnapshotFetch(deviceID: deviceID, fetch: fetch, consumerID: consumerID)
    }

    private func awaitSnapshotFetch(
        deviceID: DeviceID,
        fetch: SharedSnapshotFetch,
        consumerID: UUID
    ) async throws -> RingSnapshotSource {
        do {
            return try await withTaskCancellationHandler(operation: {
                do {
                    let value = try await fetch.task.value
                    finishSnapshotConsumer(
                        deviceID: deviceID,
                        fetchID: fetch.id,
                        consumerID: consumerID,
                        cancelIfUnused: false
                    )
                    return value
                } catch {
                    // Awaiting a shared child task can throw CancellationError
                    // before the cancellation handler's actor hop runs. Treat
                    // that path as a cancelled consumer too; otherwise the last
                    // disappearing view could accidentally leave network work
                    // running with no consumers.
                    finishSnapshotConsumer(
                        deviceID: deviceID,
                        fetchID: fetch.id,
                        consumerID: consumerID,
                        cancelIfUnused: Task.isCancelled
                    )
                    throw error
                }
            }, onCancel: {
                Task { [weak self] in
                    await self?.finishSnapshotConsumer(
                        deviceID: deviceID,
                        fetchID: fetch.id,
                        consumerID: consumerID,
                        cancelIfUnused: true
                    )
                }
            })
        } catch {
            throw RingMediaErrorMapper.map(error)
        }
    }

    private func finishSnapshotConsumer(
        deviceID: DeviceID,
        fetchID: UUID,
        consumerID: UUID,
        cancelIfUnused: Bool
    ) {
        guard var fetch = snapshotFetches[deviceID], fetch.id == fetchID else { return }
        fetch.consumerIDs.remove(consumerID)
        if fetch.consumerIDs.isEmpty {
            snapshotFetches.removeValue(forKey: deviceID)
            if cancelIfUnused { fetch.task.cancel() }
        } else {
            snapshotFetches[deviceID] = fetch
        }
    }

    private func awaitHistoryFetch(
        key: HistoryKey,
        fetch: SharedHistoryFetch,
        consumerID: UUID
    ) async throws -> RingEventHistory {
        do {
            return try await withTaskCancellationHandler(operation: {
                do {
                    let value = try await fetch.task.value
                    finishHistoryConsumer(
                        key: key,
                        fetchID: fetch.id,
                        consumerID: consumerID,
                        cancelIfUnused: false
                    )
                    return value
                } catch {
                    // Mirror snapshot cancellation: whichever cancellation path
                    // reaches the actor first must be allowed to cancel the
                    // underlying fetch when it was the final consumer.
                    finishHistoryConsumer(
                        key: key,
                        fetchID: fetch.id,
                        consumerID: consumerID,
                        cancelIfUnused: Task.isCancelled
                    )
                    throw error
                }
            }, onCancel: {
                Task { [weak self] in
                    await self?.finishHistoryConsumer(
                        key: key,
                        fetchID: fetch.id,
                        consumerID: consumerID,
                        cancelIfUnused: true
                    )
                }
            })
        } catch {
            throw RingMediaErrorMapper.map(error)
        }
    }

    private func finishHistoryConsumer(
        key: HistoryKey,
        fetchID: UUID,
        consumerID: UUID,
        cancelIfUnused: Bool
    ) {
        guard var fetch = historyFetches[key], fetch.id == fetchID else { return }
        fetch.consumerIDs.remove(consumerID)
        if fetch.consumerIDs.isEmpty {
            historyFetches.removeValue(forKey: key)
            if cancelIfUnused { fetch.task.cancel() }
        } else {
            historyFetches[key] = fetch
        }
    }

    private func storeHistory(_ history: RingEventHistory) {
        if histories[history.deviceID] == nil {
            historyOrder.append(history.deviceID)
        } else {
            touchHistory(history.deviceID)
        }
        histories[history.deviceID] = history

        while histories.count > configuration.maximumHistoryDevices,
              let oldest = historyOrder.first {
            historyOrder.removeFirst()
            histories.removeValue(forKey: oldest)
        }
    }

    private func touchHistory(_ deviceID: DeviceID) {
        historyOrder.removeAll { $0 == deviceID }
        historyOrder.append(deviceID)
    }

    private func isReusable(_ fetchedAt: Date, now: Date, interval: TimeInterval) -> Bool {
        now.timeIntervalSince(fetchedAt) >= 0 && now.timeIntervalSince(fetchedAt) < interval
    }
}
