import Foundation
import HomeCore

/// Compressed source bytes retained briefly so a different decode size does
/// not need another Ring network fetch. Source retention is memory-only and
/// bounded separately from decoded bitmaps.
struct RingSnapshotSource: Equatable, Sendable {
    var id: UUID
    var data: Data
    var fetchedAt: Date

    init(id: UUID = UUID(), data: Data, fetchedAt: Date) {
        self.id = id
        self.data = data
        self.fetchedAt = fetchedAt
    }

    var byteCost: Int { data.count }
}

/// Strictly bounded, memory-only LRU cache for Ring media. It is deliberately
/// not backed by SQLite or files: snapshots and derived media do not become
/// durable app state, and eviction is required by the design-system memory
/// budget on original iPad mini 4 hardware.
actor RingMediaCache {
    struct Configuration: Equatable, Sendable {
        var maximumDecodedBytes: Int
        var maximumDecodedEntries: Int
        var maximumSourceBytes: Int
        var maximumSourceEntries: Int

        static let `default` = Configuration(
            maximumDecodedBytes: 32 * 1024 * 1024,
            maximumDecodedEntries: 16,
            maximumSourceBytes: 8 * 1024 * 1024,
            maximumSourceEntries: 8
        )
    }

    struct Statistics: Equatable, Sendable {
        var decodedBytes: Int
        var decodedEntries: Int
        var sourceBytes: Int
        var sourceEntries: Int
    }

    private struct ThumbnailKey: Hashable {
        var deviceID: DeviceID
        var maxPixelSize: Int
    }

    private let configuration: Configuration

    // Oldest entries are at the front; a hit or replacement moves the key to
    // the back. Values are immutable image/source records.
    private var thumbnails: [ThumbnailKey: RingSnapshotImage] = [:]
    private var thumbnailOrder: [ThumbnailKey] = []
    private var totalDecodedBytes = 0

    private var sources: [DeviceID: RingSnapshotSource] = [:]
    private var sourceOrder: [DeviceID] = []
    private var totalSourceBytes = 0

    init(configuration: Configuration = .default) {
        self.configuration = configuration
    }

    func thumbnail(deviceID: DeviceID, maxPixelSize: Int) -> RingSnapshotImage? {
        let key = ThumbnailKey(deviceID: deviceID, maxPixelSize: maxPixelSize)
        guard let thumbnail = thumbnails[key] else { return nil }
        touchThumbnail(key)
        return thumbnail
    }

    func storeThumbnail(_ thumbnail: RingSnapshotImage) {
        let key = ThumbnailKey(deviceID: thumbnail.deviceID, maxPixelSize: thumbnail.maxPixelSize)
        if let existing = thumbnails[key] {
            totalDecodedBytes -= existing.decodedByteCost
            thumbnails.removeValue(forKey: key)
            thumbnailOrder.removeAll { $0 == key }
        }

        // A single oversized decode is never admitted: retaining it would make
        // the decoded-memory budget dependent on whatever Ring returned.
        guard thumbnail.decodedByteCost <= configuration.maximumDecodedBytes else {
            evictThumbnailsIfNeeded()
            return
        }

        thumbnails[key] = thumbnail
        thumbnailOrder.append(key)
        totalDecodedBytes += thumbnail.decodedByteCost
        evictThumbnailsIfNeeded(excluding: key)
    }

    func source(deviceID: DeviceID) -> RingSnapshotSource? {
        guard let source = sources[deviceID] else { return nil }
        touchSource(deviceID)
        return source
    }

    func storeSource(_ source: RingSnapshotSource, deviceID: DeviceID) {
        if let existing = sources[deviceID] {
            totalSourceBytes -= existing.byteCost
            sources.removeValue(forKey: deviceID)
            sourceOrder.removeAll { $0 == deviceID }
        }

        // A single oversized source is never admitted: retaining it would make
        // the compressed-memory budget dependent on whatever Ring returned.
        guard source.byteCost <= configuration.maximumSourceBytes else {
            evictSourcesIfNeeded()
            return
        }

        sources[deviceID] = source
        sourceOrder.append(deviceID)
        totalSourceBytes += source.byteCost
        evictSourcesIfNeeded(excluding: deviceID)
    }

    func removeAll() {
        thumbnails.removeAll()
        thumbnailOrder.removeAll()
        totalDecodedBytes = 0
        sources.removeAll()
        sourceOrder.removeAll()
        totalSourceBytes = 0
    }

    /// Memory-warning eviction: all compressed sources go, and decoded
    /// thumbnails remain only for cameras still visible on screen.
    func evictForMemoryWarning(keepingThumbnailDeviceIDs: Set<DeviceID>) {
        sources.removeAll()
        sourceOrder.removeAll()
        totalSourceBytes = 0
        for key in thumbnailOrder where !keepingThumbnailDeviceIDs.contains(key.deviceID) {
            if let removed = thumbnails.removeValue(forKey: key) {
                totalDecodedBytes -= removed.decodedByteCost
            }
        }
        thumbnailOrder.removeAll { !keepingThumbnailDeviceIDs.contains($0.deviceID) }
    }

    func statistics() -> Statistics {
        Statistics(
            decodedBytes: totalDecodedBytes,
            decodedEntries: thumbnails.count,
            sourceBytes: totalSourceBytes,
            sourceEntries: sources.count
        )
    }

    private func touchThumbnail(_ key: ThumbnailKey) {
        thumbnailOrder.removeAll { $0 == key }
        thumbnailOrder.append(key)
    }

    private func touchSource(_ key: DeviceID) {
        sourceOrder.removeAll { $0 == key }
        sourceOrder.append(key)
    }

    private func evictThumbnailsIfNeeded(excluding protectedKey: ThumbnailKey? = nil) {
        while thumbnails.count > configuration.maximumDecodedEntries
            || totalDecodedBytes > configuration.maximumDecodedBytes {
            guard let oldestKey = thumbnailOrder.first(where: { $0 != protectedKey }) else { break }
            guard let evicted = thumbnails.removeValue(forKey: oldestKey) else {
                thumbnailOrder.removeAll { $0 == oldestKey }
                continue
            }
            totalDecodedBytes -= evicted.decodedByteCost
            thumbnailOrder.removeAll { $0 == oldestKey }
        }
    }

    private func evictSourcesIfNeeded(excluding protectedKey: DeviceID? = nil) {
        while sources.count > configuration.maximumSourceEntries
            || totalSourceBytes > configuration.maximumSourceBytes {
            guard let oldestKey = sourceOrder.first(where: { $0 != protectedKey }) else { break }
            guard let evicted = sources.removeValue(forKey: oldestKey) else {
                sourceOrder.removeAll { $0 == oldestKey }
                continue
            }
            totalSourceBytes -= evicted.byteCost
            sourceOrder.removeAll { $0 == oldestKey }
        }
    }
}
