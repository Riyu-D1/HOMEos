import CoreGraphics
import Foundation
import HomeCore
import ImageIO
import Testing
@testable import HomeAppCore

private final class MutableMediaClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ current: Date) {
        self.current = current
    }

    func date() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by interval: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(interval)
        lock.unlock()
    }
}

private actor FakeRingMediaBackend: RingMediaBackend {
    var imageData: Data
    var snapshotError: RingMediaFailure?
    var snapshotDelayNanos: UInt64 = 0
    var snapshotCallCount = 0
    var snapshotCancellationCount = 0

    var historyRecords: [RingEventRecord] = []
    var historyError: RingMediaFailure?
    var historyDelayNanos: UInt64 = 0
    var historyCallCount = 0
    var requestedHistoryLimits: [Int] = []

    var recordingURLResult: URL?
    var recordingError: RingMediaFailure?
    var recordingDelayNanos: UInt64 = 0
    var recordingCallCount = 0
    var recordingCancellationCount = 0

    init(imageData: Data = Data(), historyRecords: [RingEventRecord] = []) {
        self.imageData = imageData
        self.historyRecords = historyRecords
    }

    func snapshot(deviceID: DeviceID) async throws -> Data {
        snapshotCallCount += 1
        if snapshotDelayNanos > 0 {
            do {
                try await Task.sleep(nanoseconds: snapshotDelayNanos)
            } catch {
                snapshotCancellationCount += 1
                throw error
            }
        }
        if let snapshotError { throw snapshotError }
        return imageData
    }

    func eventHistory(deviceID: DeviceID, limit: Int) async throws -> [RingEventRecord] {
        historyCallCount += 1
        requestedHistoryLimits.append(limit)
        if historyDelayNanos > 0 {
            try await Task.sleep(nanoseconds: historyDelayNanos)
        }
        if let historyError { throw historyError }
        return historyRecords
    }

    func recordingURL(deviceID: DeviceID, dingID: String) async throws -> URL {
        recordingCallCount += 1
        if recordingDelayNanos > 0 {
            do {
                try await Task.sleep(nanoseconds: recordingDelayNanos)
            } catch {
                recordingCancellationCount += 1
                throw error
            }
        }
        if let recordingError { throw recordingError }
        guard let recordingURLResult else { throw RingMediaFailure.recordingUnavailable }
        return recordingURLResult
    }

    func setSnapshotError(_ error: RingMediaFailure?) {
        snapshotError = error
    }

    func setImageData(_ data: Data) {
        imageData = data
    }

    func setSnapshotDelayNanos(_ value: UInt64) {
        snapshotDelayNanos = value
    }

    func setHistoryDelayNanos(_ value: UInt64) {
        historyDelayNanos = value
    }

    func setRecordingURLResult(_ url: URL?) {
        recordingURLResult = url
    }

    func setRecordingDelayNanos(_ value: UInt64) {
        recordingDelayNanos = value
    }
}

private func makeTestCGImage(width: Int, height: Int) throws -> CGImage {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
    let imageContext = try #require(context)
    imageContext.setFillColor(red: 0.2, green: 0.45, blue: 0.8, alpha: 1)
    imageContext.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return try #require(imageContext.makeImage())
}

private func makeTestJPEGData(width: Int, height: Int) throws -> Data {
    let image = try makeTestCGImage(width: width, height: height)
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)
    let imageDestination = try #require(destination)
    CGImageDestinationAddImage(imageDestination, image, nil)
    try #require(CGImageDestinationFinalize(imageDestination))
    return data as Data
}

private func makeRingEvent(id: String, kind: String = "motion", recordingStatus: String? = "ready") -> RingEventRecord {
    RingEventRecord(
        id: id,
        deviceNativeID: "camera-1",
        kind: kind,
        state: kind,
        occurredAt: Date(timeIntervalSince1970: 1_700_000_000),
        recordingStatus: recordingStatus
    )
}

func makeRingCameraDevice(
    nativeID: String = "camera-1",
    integrationID: IntegrationID = "ring.main",
    recordingEnabled: Bool = true
) -> Device {
    Device(
        id: DeviceID(integrationID: integrationID, nativeID: nativeID),
        integrationID: integrationID,
        nativeID: nativeID,
        roomID: nil,
        name: "Front Doorbell",
        capabilities: [
            .camera(CameraCapability(supportsSnapshot: true, supportsLiveStream: false, supportsRecordingHistory: recordingEnabled)),
            .motionEvents(EventCapability()),
            .dingEvents(EventCapability())
        ],
        state: DeviceState(
            values: [:],
            updatedAt: Date(timeIntervalSince1970: 1_000),
            isReachable: true,
            isStale: false,
            source: "test"
        ),
        connectivity: .online
    )
}

struct RingMediaServiceTests {
    @Test func snapshotDecodeDownsamplesAndCachesWithoutDuplicateFetch() async throws {
        let jpeg = try makeTestJPEGData(width: 800, height: 450)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        let service = RingMediaService(backend: backend)
        let deviceID = DeviceID(integrationID: "ring.main", nativeID: "camera-1")

        let first = try await service.snapshot(deviceID: deviceID, maxPixelSize: 200)
        #expect(max(first.width, first.height) <= 200)
        #expect(first.width > 0)
        #expect(first.height > 0)
        #expect(first.decodedByteCost <= 200 * 200 * 4)
        #expect(await backend.snapshotCallCount == 1)

        let second = try await service.snapshot(deviceID: deviceID, maxPixelSize: 200)
        #expect(second.id == first.id)
        #expect(await backend.snapshotCallCount == 1)

        let refreshed = try await service.snapshot(deviceID: deviceID, maxPixelSize: 200, forceRefresh: true)
        #expect(refreshed.id != first.id)
        #expect(refreshed.sourceID != first.sourceID)
        #expect(await backend.snapshotCallCount == 2)
    }

    @Test func snapshotDecodeDoesNotUpscaleSmallerSourceImages() async throws {
        let jpeg = try makeTestJPEGData(width: 320, height: 180)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        let service = RingMediaService(backend: backend)
        let deviceID = DeviceID(integrationID: "ring.main", nativeID: "camera-1")

        let image = try await service.snapshot(deviceID: deviceID, maxPixelSize: 1024)
        #expect(image.width == 320)
        #expect(image.height == 180)
    }

    @Test func concurrentSnapshotRequestsShareOneInFlightNetworkFetch() async throws {
        let jpeg = try makeTestJPEGData(width: 640, height: 360)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        await backend.setSnapshotError(nil)
        await backend.setSnapshotDelayNanos(80_000_000)
        let service = RingMediaService(backend: backend)
        let deviceID = DeviceID(integrationID: "ring.main", nativeID: "camera-1")

        async let first = service.snapshot(deviceID: deviceID, maxPixelSize: 200)
        async let second = service.snapshot(deviceID: deviceID, maxPixelSize: 200)
        async let third = service.snapshot(deviceID: deviceID, maxPixelSize: 320)
        let results = try await (first, second, third)

        #expect(await backend.snapshotCallCount == 1)
        #expect(results.0.maxPixelSize == 200)
        #expect(results.2.maxPixelSize == 320)
        #expect(results.0.sourceID == results.1.sourceID)
        #expect(results.0.sourceID == results.2.sourceID)
    }

    @Test func cancellingOnlySnapshotConsumerCancelsUnderlyingFetch() async throws {
        let jpeg = try makeTestJPEGData(width: 320, height: 180)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        await backend.setSnapshotDelayNanos(10_000_000_000)
        let service = RingMediaService(backend: backend)
        let deviceID = DeviceID(integrationID: "ring.main", nativeID: "camera-1")

        let task = Task {
            try await service.snapshot(deviceID: deviceID, maxPixelSize: 160)
        }
        let started = await waitUntil {
            await backend.snapshotCallCount == 1
        }
        #expect(started)

        task.cancel()
        do {
            _ = try await task.value
            Issue.record("snapshot should have been cancelled")
        } catch {
            #expect(RingMediaErrorMapper.map(error) == .cancelled)
        }
        let cancellationObserved = await waitUntil {
            await backend.snapshotCancellationCount == 1
        }
        #expect(cancellationObserved)
        let statistics = await service.cacheStatistics()
        #expect(statistics.decodedEntries == 0)
        #expect(statistics.sourceEntries == 0)
    }

    @Test func decodedAndSourceCachesRemainStrictlyBounded() async throws {
        let cache = RingMediaCache(configuration: RingMediaCache.Configuration(
            maximumDecodedBytes: 5_000,
            maximumDecodedEntries: 2,
            maximumSourceBytes: 100,
            maximumSourceEntries: 2
        ))
        let image = try makeTestCGImage(width: 32, height: 32) // 4,096 byte conservative RGBA cost
        let firstID = DeviceID(integrationID: "ring.main", nativeID: "camera-1")
        let secondID = DeviceID(integrationID: "ring.main", nativeID: "camera-2")

        await cache.storeThumbnail(RingSnapshotImage(deviceID: firstID, image: image, maxPixelSize: 10, fetchedAt: Date()))
        await cache.storeThumbnail(RingSnapshotImage(deviceID: secondID, image: image, maxPixelSize: 10, fetchedAt: Date()))
        var statistics = await cache.statistics()
        #expect(statistics.decodedBytes <= 5_000)
        #expect(statistics.decodedEntries == 1)

        await cache.storeSource(RingSnapshotSource(data: Data(repeating: 1, count: 60), fetchedAt: Date()), deviceID: firstID)
        await cache.storeSource(RingSnapshotSource(data: Data(repeating: 1, count: 60), fetchedAt: Date()), deviceID: secondID)
        statistics = await cache.statistics()
        #expect(statistics.sourceBytes <= 100)
        #expect(statistics.sourceEntries <= 1)

        // An individually oversized object is never admitted, even if evicting
        // every older object would otherwise make room for it.
        await cache.storeSource(RingSnapshotSource(data: Data(repeating: 1, count: 101), fetchedAt: Date()), deviceID: firstID)
        statistics = await cache.statistics()
        #expect(statistics.sourceBytes <= 100)
    }

    @Test func historyIsClampedDeduplicatedAndBrieflyReusedWithoutPolling() async throws {
        let records = (0..<14).map { makeRingEvent(id: "event-\($0)", kind: $0.isMultiple(of: 2) ? "motion" : "ding") }
        let backend = FakeRingMediaBackend(historyRecords: records)
        await backend.setHistoryDelayNanos(50_000_000)
        let service = RingMediaService(backend: backend)
        let deviceID = DeviceID(integrationID: "ring.main", nativeID: "camera-1")

        async let first = service.eventHistory(deviceID: deviceID, limit: 20)
        async let second = service.eventHistory(deviceID: deviceID, limit: 20)
        let histories = try await (first, second)

        #expect(await backend.historyCallCount == 1)
        #expect(await backend.requestedHistoryLimits == [10])
        #expect(histories.0.events.count == 10)
        #expect(histories.1.fetchedAt == histories.0.fetchedAt)

        let cached = try await service.eventHistory(deviceID: deviceID, limit: 20)
        #expect(cached.fetchedAt == histories.0.fetchedAt)
        #expect(await backend.historyCallCount == 1)

        _ = try await service.eventHistory(deviceID: deviceID, limit: 20, forceRefresh: true)
        #expect(await backend.historyCallCount == 2)
    }


    @Test func invalidSnapshotBytesAreNotCachedAsReusableSource() async throws {
        let backend = FakeRingMediaBackend(imageData: Data("not a jpeg".utf8))
        let service = RingMediaService(backend: backend)
        let deviceID = DeviceID(integrationID: "ring.main", nativeID: "camera-1")

        do {
            _ = try await service.snapshot(deviceID: deviceID)
            Issue.record("invalid snapshot bytes should fail decode")
        } catch {
            #expect(RingMediaErrorMapper.map(error) == .invalidMedia)
        }
        let emptyStatistics = await service.cacheStatistics()
        #expect(emptyStatistics.sourceEntries == 0)
        #expect(emptyStatistics.decodedEntries == 0)

        await backend.setImageData(try makeTestJPEGData(width: 320, height: 180))
        _ = try await service.snapshot(deviceID: deviceID, forceRefresh: true)
        #expect(await backend.snapshotCallCount == 2)
        let statistics = await service.cacheStatistics()
        #expect(statistics.sourceEntries == 1)
        #expect(statistics.decodedEntries == 1)
    }

    @Test func structuredErrorMappingDoesNotCarrySensitiveResponseText() {
        #expect(RingMediaErrorMapper.map(RingError.reauthenticationRequired) == .authenticationRequired)
        #expect(RingMediaErrorMapper.map(RingError.rateLimited(retryAfterSeconds: 12)) == .rateLimited(retryAfterSeconds: 12))
        #expect(RingMediaErrorMapper.map(RingError.api("HTTP 403 subscription encryption signed-token-detail")) == .accessRestricted)
        #expect(RingMediaErrorMapper.map(RingError.api("HTTP 404 recording missing signed-token-detail")) == .recordingUnavailable)
        #expect(RingMediaErrorMapper.map(HomeCoreError.network("offline")) == .connectionUnavailable)
        #expect(RingMediaErrorMapper.map(HomeCoreError.deviceUnavailable("camera offline")) == .deviceUnavailable)
    }
}

@MainActor
struct RingMediaCoordinatorTests {
    @Test func tileAndDetailShareBoundedSnapshotAndHistoryFetches() async throws {
        let jpeg = try makeTestJPEGData(width: 640, height: 360)
        let records = [makeRingEvent(id: "motion-1"), makeRingEvent(id: "ding-1", kind: "ding")]
        let backend = FakeRingMediaBackend(imageData: jpeg, historyRecords: records)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(service: service)
        let device = makeRingCameraDevice()

        coordinator.cameraTileAppeared(device: device)
        let snapshotLoaded = await waitUntil {
            coordinator.snapshotState(for: device.id).image != nil
        }
        #expect(snapshotLoaded)
        #expect(await backend.snapshotCallCount == 1)

        coordinator.detailAppeared(device: device)
        let historyLoaded = await waitUntil {
            coordinator.historyState(for: device.id).history != nil
        }
        #expect(historyLoaded)
        #expect(await backend.snapshotCallCount == 1)
        #expect(await backend.historyCallCount == 1)
        #expect(coordinator.historyState(for: device.id).history?.events.map(\.id) == ["motion-1", "ding-1"])

        // The tile can disappear while the sheet remains open; the detail is
        // still a snapshot consumer, so media work/state must not be cancelled.
        coordinator.cameraTileDisappeared(deviceID: device.id)
        #expect(coordinator.snapshotState(for: device.id).image != nil)
        coordinator.detailDisappeared(deviceID: device.id)
    }

    @Test func explicitRingIntegrationKindControlsOpaqueInstanceEligibility() async throws {
        let jpeg = try makeTestJPEGData(width: 320, height: 180)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(service: service)
        let opaqueRing = makeRingCameraDevice(integrationID: "instance-7f23")

        coordinator.cameraTileAppeared(device: opaqueRing, integrationKind: .ring)
        let loaded = await waitUntil {
            coordinator.snapshotState(for: opaqueRing.id).image != nil
        }
        #expect(loaded)
        #expect(await backend.snapshotCallCount == 1)
        coordinator.cameraTileDisappeared(deviceID: opaqueRing.id)

        let explicitNonRing = makeRingCameraDevice(nativeID: "camera-2", integrationID: "instance-7f23")
        coordinator.cameraTileAppeared(device: explicitNonRing, integrationKind: .tapo)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await backend.snapshotCallCount == 1)
    }

    @Test func demandDrivenFailureBackoffDoesNotBlockExplicitRetryForOrdinaryFailure() async throws {
        let jpeg = try makeTestJPEGData(width: 320, height: 180)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        await backend.setSnapshotError(.connectionUnavailable)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(service: service)
        let device = makeRingCameraDevice()

        coordinator.cameraTileAppeared(device: device)
        let failed = await waitUntil {
            coordinator.snapshotState(for: device.id).failure != nil
        }
        #expect(failed)
        #expect(coordinator.snapshotState(for: device.id).failure == .connectionUnavailable)
        #expect(await backend.snapshotCallCount == 1)

        coordinator.cameraTileDisappeared(deviceID: device.id)
        coordinator.cameraTileAppeared(device: device)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await backend.snapshotCallCount == 1)

        await backend.setSnapshotError(nil)
        coordinator.refreshSnapshot(device: device)
        let recovered = await waitUntil {
            coordinator.snapshotState(for: device.id).image != nil
        }
        #expect(recovered)
        #expect(await backend.snapshotCallCount == 2)
        coordinator.cameraTileDisappeared(deviceID: device.id)
    }

    @Test func rateLimitWithoutRetryAfterBlocksExplicitRetryDuringBackoff() async throws {
        let jpeg = try makeTestJPEGData(width: 320, height: 180)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        await backend.setSnapshotError(.rateLimited(retryAfterSeconds: nil))
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(service: service)
        let device = makeRingCameraDevice()

        coordinator.cameraTileAppeared(device: device)
        let failed = await waitUntil {
            coordinator.snapshotState(for: device.id).failure != nil
        }
        #expect(failed)
        #expect(await backend.snapshotCallCount == 1)

        coordinator.refreshSnapshot(device: device)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await backend.snapshotCallCount == 1)
        coordinator.cameraTileDisappeared(deviceID: device.id)
    }

    @Test func disappearingLastSnapshotConsumerCancelsInFlightFetchWithoutFailureCopy() async throws {
        let jpeg = try makeTestJPEGData(width: 320, height: 180)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        await backend.setSnapshotDelayNanos(10_000_000_000)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(service: service)
        let device = makeRingCameraDevice()

        coordinator.cameraTileAppeared(device: device)
        let started = await waitUntil {
            await backend.snapshotCallCount == 1
        }
        #expect(started)
        #expect(coordinator.snapshotState(for: device.id).isLoading)

        coordinator.cameraTileDisappeared(deviceID: device.id)
        let cancelled = await waitUntil {
            await backend.snapshotCancellationCount == 1
        }
        #expect(cancelled)
        let state = coordinator.snapshotState(for: device.id)
        #expect(!state.isLoading)
        #expect(state.image == nil)
        #expect(state.failure == nil)
    }

    @Test func duplicateVisibleTilesKeepSharedFetchAliveUntilLastOneDisappears() async throws {
        let jpeg = try makeTestJPEGData(width: 320, height: 180)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        await backend.setSnapshotDelayNanos(10_000_000_000)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(service: service)
        let device = makeRingCameraDevice()

        // The same camera can be visible in Favourites and its room at once.
        coordinator.cameraTileAppeared(device: device)
        coordinator.cameraTileAppeared(device: device)
        let started = await waitUntil {
            await backend.snapshotCallCount == 1
        }
        #expect(started)

        coordinator.cameraTileDisappeared(deviceID: device.id)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await backend.snapshotCancellationCount == 0)
        #expect(coordinator.snapshotState(for: device.id).isLoading)

        coordinator.cameraTileDisappeared(deviceID: device.id)
        let cancelled = await waitUntil {
            await backend.snapshotCancellationCount == 1
        }
        #expect(cancelled)
        #expect(!coordinator.snapshotState(for: device.id).isLoading)
    }

    @Test func disappearingDropsInvisibleBitmapReferenceWhileBoundedCacheAllowsReuse() async throws {
        let jpeg = try makeTestJPEGData(width: 320, height: 180)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(service: service)
        let device = makeRingCameraDevice()

        coordinator.cameraTileAppeared(device: device)
        let loaded = await waitUntil {
            coordinator.snapshotState(for: device.id).image != nil
        }
        #expect(loaded)
        #expect(await backend.snapshotCallCount == 1)

        coordinator.cameraTileDisappeared(deviceID: device.id)
        #expect(coordinator.snapshotState(for: device.id).image == nil)
        #expect(await service.cacheStatistics().decodedEntries == 1)

        coordinator.cameraTileAppeared(device: device)
        let reused = await waitUntil {
            coordinator.snapshotState(for: device.id).image != nil
        }
        #expect(reused)
        #expect(await backend.snapshotCallCount == 1)
        coordinator.cameraTileDisappeared(deviceID: device.id)
    }

    @Test func cancellingRefreshPreservesPriorFailureTruthAndStaleImage() async throws {
        let jpeg = try makeTestJPEGData(width: 320, height: 180)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(service: service)
        let device = makeRingCameraDevice()

        coordinator.cameraTileAppeared(device: device)
        let loaded = await waitUntil {
            coordinator.snapshotState(for: device.id).image != nil
        }
        #expect(loaded)

        await backend.setSnapshotError(.connectionUnavailable)
        coordinator.refreshSnapshot(device: device)
        let failed = await waitUntil {
            coordinator.snapshotState(for: device.id).failure == .connectionUnavailable
        }
        #expect(failed)

        await backend.setSnapshotError(nil)
        await backend.setSnapshotDelayNanos(10_000_000_000)
        coordinator.refreshSnapshot(device: device)
        #expect(coordinator.snapshotState(for: device.id).isLoading)
        #expect(coordinator.snapshotState(for: device.id).failure == .connectionUnavailable)
        let replacementStarted = await waitUntil {
            await backend.snapshotCallCount == 3
        }
        #expect(replacementStarted)

        coordinator.cameraTileDisappeared(deviceID: device.id)
        let cancelled = await waitUntil {
            await backend.snapshotCancellationCount == 1
        }
        #expect(cancelled)
        let state = coordinator.snapshotState(for: device.id)
        #expect(!state.isLoading)
        #expect(state.image != nil)
        #expect(state.failure == .connectionUnavailable)
    }

    @Test func invisibleFailedStaleSnapshotsRemainByteBounded() async throws {
        let jpeg = try makeTestJPEGData(width: 8, height: 8)
        let probe = try #require(RingSnapshotDecoder.decode(
            data: jpeg,
            deviceID: DeviceID(integrationID: "ring.main", nativeID: "probe"),
            maxPixelSize: 1024,
            fetchedAt: Date(timeIntervalSince1970: 1_000),
            sourceID: UUID()
        ))
        let backend = FakeRingMediaBackend(imageData: jpeg)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(
            service: service,
            configuration: RingMediaCoordinator.Configuration(
                maximumRetainedFailedSnapshotBytes: probe.decodedByteCost * 2
            )
        )
        let devices = (1...3).map { makeRingCameraDevice(nativeID: "camera-\($0)") }

        for device in devices {
            coordinator.cameraTileAppeared(device: device)
            let loaded = await waitUntil {
                coordinator.snapshotState(for: device.id).image != nil
            }
            #expect(loaded)

            await backend.setSnapshotError(.connectionUnavailable)
            coordinator.refreshSnapshot(device: device)
            let failed = await waitUntil {
                coordinator.snapshotState(for: device.id).failure == .connectionUnavailable
            }
            #expect(failed)
            coordinator.cameraTileDisappeared(deviceID: device.id)
            await backend.setSnapshotError(nil)
        }

        // Three equally sized failed/stale images cannot fit in a two-image
        // byte budget. Eviction drops only the oldest bitmap reference; the
        // failure truth itself remains available for a later honest retry.
        #expect(coordinator.snapshotState(for: devices[0].id).image == nil)
        #expect(coordinator.snapshotState(for: devices[0].id).failure == .connectionUnavailable)
        #expect(coordinator.snapshotState(for: devices[1].id).image != nil)
        #expect(coordinator.snapshotState(for: devices[2].id).image != nil)
    }

    @Test func oversizedInvisibleFailedSnapshotIsNeverRetained() async throws {
        let jpeg = try makeTestJPEGData(width: 8, height: 8)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(
            service: service,
            configuration: RingMediaCoordinator.Configuration(maximumRetainedFailedSnapshotBytes: 1)
        )
        let device = makeRingCameraDevice()

        coordinator.cameraTileAppeared(device: device)
        let loaded = await waitUntil {
            coordinator.snapshotState(for: device.id).image != nil
        }
        #expect(loaded)
        await backend.setSnapshotError(.connectionUnavailable)
        coordinator.refreshSnapshot(device: device)
        let failed = await waitUntil {
            coordinator.snapshotState(for: device.id).failure == .connectionUnavailable
        }
        #expect(failed)

        coordinator.cameraTileDisappeared(deviceID: device.id)
        #expect(coordinator.snapshotState(for: device.id).image == nil)
        #expect(coordinator.snapshotState(for: device.id).failure == .connectionUnavailable)
    }

    @Test func backgroundClearsMemoryAndForegroundRestartsOnlyVisibleDemand() async throws {
        let jpeg = try makeTestJPEGData(width: 320, height: 180)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(service: service)
        let device = makeRingCameraDevice()

        coordinator.cameraTileAppeared(device: device)
        let loaded = await waitUntil {
            coordinator.snapshotState(for: device.id).image != nil
        }
        #expect(loaded)
        #expect(await backend.snapshotCallCount == 1)

        await coordinator.clearInMemoryMedia()
        #expect(coordinator.snapshotState(for: device.id).image == nil)
        #expect(await service.cacheStatistics().decodedEntries == 0)
        #expect(await service.cacheStatistics().sourceEntries == 0)

        coordinator.resumeVisibleMedia()
        let reloaded = await waitUntil {
            coordinator.snapshotState(for: device.id).image != nil
        }
        #expect(reloaded)
        #expect(await backend.snapshotCallCount == 2)
        coordinator.cameraTileDisappeared(deviceID: device.id)
    }

    @Test func foregroundBackoffSuppressionRestoresFailureTruthWithoutNetworkRetry() async throws {
        let jpeg = try makeTestJPEGData(width: 320, height: 180)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        await backend.setSnapshotError(.connectionUnavailable)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(service: service)
        let device = makeRingCameraDevice()

        coordinator.cameraTileAppeared(device: device)
        let failed = await waitUntil {
            coordinator.snapshotState(for: device.id).failure == .connectionUnavailable
        }
        #expect(failed)
        #expect(await backend.snapshotCallCount == 1)

        await coordinator.clearInMemoryMedia()
        #expect(coordinator.snapshotState(for: device.id).failure == nil)

        coordinator.resumeVisibleMedia()
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(coordinator.snapshotState(for: device.id).failure == .connectionUnavailable)
        #expect(!coordinator.snapshotState(for: device.id).isLoading)
        #expect(await backend.snapshotCallCount == 1)
        coordinator.cameraTileDisappeared(deviceID: device.id)
    }

    @Test func recordingPreparationDeduplicatesAndDoesNotPublishSignedURL() async throws {
        let signedURL = try #require(URL(string: "https://media.ring.example/clip.mp4?signed-token=secret"))
        let backend = FakeRingMediaBackend()
        await backend.setRecordingURLResult(signedURL)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(service: service)
        let device = makeRingCameraDevice()

        let first = coordinator.prepareRecording(deviceID: device.id, dingID: "event-1")
        let second = coordinator.prepareRecording(deviceID: device.id, dingID: "event-1")
        let urls = try await (first.value, second.value)

        #expect(urls.0 == signedURL)
        #expect(urls.1 == signedURL)
        #expect(await backend.recordingCallCount == 1)
        let state = coordinator.recordingPreparationState(for: "event-1")
        #expect(!state.isLoading)
        #expect(state.failure == nil)
    }

    @Test func cancellingRecordingPreparationCancelsSharedNetworkWorkWithoutFailureCopy() async throws {
        let signedURL = try #require(URL(string: "https://media.ring.example/clip.mp4?signed-token=secret"))
        let backend = FakeRingMediaBackend()
        await backend.setRecordingURLResult(signedURL)
        await backend.setRecordingDelayNanos(5_000_000_000)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(service: service)
        let device = makeRingCameraDevice()

        let preparation = coordinator.prepareRecording(deviceID: device.id, dingID: "event-1")
        let started = await waitUntil {
            await backend.recordingCallCount == 1
        }
        #expect(started)

        coordinator.cancelRecordingPreparation(deviceID: device.id, dingID: "event-1")
        let cancelled = await waitUntil {
            await backend.recordingCancellationCount == 1
        }
        #expect(cancelled)
        #expect(coordinator.recordingPreparationState(for: "event-1").isLoading == false)
        #expect(coordinator.recordingPreparationState(for: "event-1").failure == nil)
        preparation.cancel()
    }

    @Test func ringRetryAfterExtendsDemandDrivenFailureBackoff() async throws {
        let jpeg = try makeTestJPEGData(width: 320, height: 180)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        await backend.setSnapshotError(.rateLimited(retryAfterSeconds: 300))
        let clock = MutableMediaClock(Date(timeIntervalSince1970: 2_000))
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(
            service: service,
            configuration: RingMediaCoordinator.Configuration(
                snapshotFailureRetryInterval: 1,
                dateProvider: { clock.date() }
            )
        )
        let device = makeRingCameraDevice()

        coordinator.cameraTileAppeared(device: device)
        let failed = await waitUntil {
            coordinator.snapshotState(for: device.id).failure != nil
        }
        #expect(failed)
        #expect(await backend.snapshotCallCount == 1)

        // Even an explicit refresh must honour Ring's retry-after interval.
        coordinator.refreshSnapshot(device: device)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await backend.snapshotCallCount == 1)

        await backend.setSnapshotError(nil)
        clock.advance(by: 30)
        coordinator.cameraTileDisappeared(deviceID: device.id)
        coordinator.cameraTileAppeared(device: device)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await backend.snapshotCallCount == 1)

        clock.advance(by: 270)
        coordinator.cameraTileDisappeared(deviceID: device.id)
        coordinator.cameraTileAppeared(device: device)
        let recovered = await waitUntil {
            coordinator.snapshotState(for: device.id).image != nil
        }
        #expect(recovered)
        #expect(await backend.snapshotCallCount == 2)
        coordinator.cameraTileDisappeared(deviceID: device.id)
    }

    @Test func nonRingAndDisabledSampleCoordinatorNeverFetchMedia() async throws {
        let jpeg = try makeTestJPEGData(width: 320, height: 180)
        let backend = FakeRingMediaBackend(imageData: jpeg)
        let service = RingMediaService(backend: backend)
        let coordinator = RingMediaCoordinator(service: service)
        let nonRingCamera = makeRingCameraDevice(integrationID: "sample.ring")
        coordinator.cameraTileAppeared(device: nonRingCamera)
        coordinator.detailAppeared(device: nonRingCamera)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await backend.snapshotCallCount == 0)
        #expect(await backend.historyCallCount == 0)

        let disabled = RingMediaCoordinator.disabled()
        disabled.detailAppeared(device: makeRingCameraDevice())
        #expect(disabled.snapshotState(for: makeRingCameraDevice().id).image == nil)
        #expect(disabled.historyState(for: makeRingCameraDevice().id).history == nil)
    }
}
