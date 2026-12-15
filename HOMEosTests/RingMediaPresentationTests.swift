import CoreGraphics
import Foundation
import Testing
import HomeAppCore
import HomeCore
@testable import HOMEos

/// Pure presentation tests for Ring media copy, delayed-history row ordering,
/// conservative recording availability and explicit no-live-view truthfulness.
struct RingMediaPresentationTests {
    private let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func historyRowsContainOnlyMotionAndDingNewestFirst() {
        let device = ringDevice(recordingEnabled: true)
        let events = [
            ringEvent(id: "unknown-new", kind: "snapshot", occurredAt: referenceDate.addingTimeInterval(30)),
            ringEvent(id: "ding-old", kind: "ding", occurredAt: referenceDate),
            ringEvent(id: "motion-new", kind: "motion", occurredAt: referenceDate.addingTimeInterval(20)),
            ringEvent(id: "motion-middle", kind: "motion", occurredAt: referenceDate.addingTimeInterval(10))
        ]

        let rows = RingMediaPresentation.historyRows(events: events, device: device, now: referenceDate.addingTimeInterval(140))
        #expect(rows.map(\.eventID) == ["motion-new", "motion-middle", "ding-old"])
        #expect(rows.map(\.title) == ["Motion", "Motion", "Doorbell"])
        #expect(rows.first?.occurrenceCopy == "Detected about 2 min ago")
    }

    @Test func recordingAvailabilityIsConservativeAndCapabilityAware() {
        let recordingDevice = ringDevice(recordingEnabled: true)
        let nonRecordingDevice = ringDevice(recordingEnabled: false)

        let ready = ringEvent(id: "ready", recordingStatus: "ready")
        let processing = ringEvent(id: "processing", recordingStatus: "in_progress")
        let unavailable = ringEvent(id: "unavailable", recordingStatus: "expired")
        let unknown = ringEvent(id: "unknown", recordingStatus: nil)
        let unrecognized = ringEvent(id: "unrecognized", recordingStatus: "ring-future-state")

        #expect(RingMediaEligibility.recordingAvailability(device: recordingDevice, event: ready) == .ready)
        #expect(RingMediaEligibility.recordingAvailability(device: recordingDevice, event: processing) == .processing)
        #expect(RingMediaEligibility.recordingAvailability(device: recordingDevice, event: unavailable) == .unavailable)
        #expect(RingMediaEligibility.recordingAvailability(device: recordingDevice, event: unknown) == .unknown)
        #expect(RingMediaEligibility.recordingAvailability(device: recordingDevice, event: unrecognized) == .unknown)
        #expect(RingMediaEligibility.recordingAvailability(device: nonRecordingDevice, event: ready) == .unsupported)

        let rows = RingMediaPresentation.historyRows(events: [ready], device: recordingDevice, now: referenceDate)
        #expect(rows.first?.canPreparePlayback == true)
        let unsupportedRows = RingMediaPresentation.historyRows(events: [ready], device: nonRecordingDevice, now: referenceDate)
        #expect(unsupportedRows.first?.canPreparePlayback == false)
        #expect(unsupportedRows.first?.recordingCopy == "Recording isn’t available for this camera.")
    }

    @Test func inactiveRingSubscriptionIsNamedWhenRecordingIsUnsupported() {
        let device = ringDevice(
            recordingEnabled: false,
            metadata: ["ring.recordingSubscriptionInactive": "true"]
        )
        let rows = RingMediaPresentation.historyRows(
            events: [ringEvent(id: "ready", recordingStatus: "ready")],
            device: device,
            now: referenceDate
        )
        #expect(rows.first?.recordingCopy == "Recording isn’t available for this camera. Ring reports no active recording subscription.")
    }

    @Test func mediaCopyNamesUncertaintyWithoutSecretsOrSignedURLMaterial() {
        let accessCopy = RingMediaPresentation.snapshotFailureCopy(.accessRestricted)
        #expect(accessCopy.contains("Subscription or encryption"))
        #expect(!accessCopy.contains("signed-token"))
        #expect(!accessCopy.contains("http"))

        let playbackCopy = RingMediaPresentation.recordingFailureCopy(.recordingUnavailable)
        #expect(playbackCopy.contains("expired"))
        #expect(!playbackCopy.contains("token"))

        let invalidRecordingCopy = RingMediaPresentation.recordingFailureCopy(.invalidMedia)
        #expect(invalidRecordingCopy == "Ring returned a recording response HOMEos couldn’t use.")
        #expect(!invalidRecordingCopy.contains("token"))

        let snapshotUnavailableCopy = RingMediaPresentation.snapshotFailureCopy(.recordingUnavailable)
        #expect(snapshotUnavailableCopy == "This snapshot isn’t available.")

        let rateLimitCopy = RingMediaPresentation.historyFailureCopy(.rateLimited(retryAfterSeconds: 42))
        #expect(rateLimitCopy.contains("42 seconds"))
    }

    @MainActor @Test func playbackOwnerCancellationCancelsUnusedRecordingURLFetch() async throws {
        let backend = DelayedRecordingBackend()
        let coordinator = RingMediaCoordinator(service: RingMediaService(backend: backend))
        let playbackModel = RingRecordingPlaybackModel()
        let device = ringDevice()

        playbackModel.playRecording(deviceID: device.id, eventID: "event-1", coordinator: coordinator)
        #expect(playbackModel.isPreparing)
        let firstStarted = await waitForCondition {
            await backend.recordingCallCount == 1
        }
        #expect(firstStarted)

        // Switching rows cancels the first request without letting its stale
        // completion clear the replacement request.
        playbackModel.playRecording(deviceID: device.id, eventID: "event-2", coordinator: coordinator)
        #expect(playbackModel.requestedPlaybackEventID == "event-2")
        let replacementStarted = await waitForCondition {
            await backend.recordingCallCount == 2
        }
        #expect(replacementStarted)

        playbackModel.cancelPlayback(deviceID: device.id, coordinator: coordinator)
        #expect(!playbackModel.isPreparing)
        #expect(playbackModel.playbackEventID == nil)
        #expect(playbackModel.player == nil)

        let cancelled = await waitForCondition {
            await backend.recordingCancellationCount == 2
        }
        #expect(cancelled)
        #expect(coordinator.recordingPreparationState(for: "event-1").failure == nil)
        #expect(coordinator.recordingPreparationState(for: "event-2").failure == nil)
    }

    @Test func liveViewAndSampleCopyNeverOfferLiveOrFakeMedia() {
        #expect(RingMediaPresentation.liveViewUnavailableCopy == "Live view isn’t available in HOMEos. It is being assessed separately.")
        #expect(RingMediaPresentation.cloudHistoryDelayCopy.contains("delayed"))
        #expect(RingMediaPresentation.cloudHistoryDelayCopy.contains("isn’t realtime"))
        #expect(RingMediaPresentation.recordingUncertaintyCopy.contains("subscription and encryption"))
    }

    @Test func tileAccessibilityStatesSnapshotAsStillNotLive() throws {
        let base = "Battery 84%"
        let failed = RingSnapshotMediaState(image: nil, isLoading: false, failure: .connectionUnavailable, lastFailureAt: referenceDate)
        let copy = RingMediaPresentation.tileAccessibilityValue(base: base, state: failed)
        #expect(copy.contains(base))
        #expect(copy.contains("Snapshot unavailable"))
        #expect(!copy.contains("live view is available"))

        let cgImage = try makeTinyCGImage()
        let snapshot = RingSnapshotImage(
            deviceID: ringDevice().id,
            image: cgImage,
            maxPixelSize: 1024,
            fetchedAt: referenceDate
        )
        let imageCopy = RingMediaPresentation.tileAccessibilityValue(
            base: base,
            state: RingSnapshotMediaState(image: snapshot)
        )
        #expect(imageCopy.contains("capture time not reported"))
        #expect(imageCopy.contains("not live view"))

        let staleCopy = RingMediaPresentation.tileAccessibilityValue(
            base: base,
            state: RingSnapshotMediaState(image: snapshot, failure: .connectionUnavailable, lastFailureAt: referenceDate)
        )
        #expect(staleCopy.contains("Snapshot unavailable"))
        #expect(staleCopy.contains("Showing an earlier snapshot that may be stale."))
    }

    @Test func historySubjectReflectsReportedEventCapabilities() {
        let motionOnly = ringDevice(includeDing: false)
        let motionAndDing = ringDevice(includeDing: true)
        #expect(RingMediaPresentation.historySubjectCopy(device: motionOnly) == "motion events")
        #expect(RingMediaPresentation.historySubjectCopy(device: motionAndDing) == "motion and doorbell events")
    }

    private func ringDevice(
        recordingEnabled: Bool = true,
        includeDing: Bool = true,
        metadata: [String: String] = [:]
    ) -> Device {
        var capabilities: [Capability] = [
            .camera(CameraCapability(supportsSnapshot: true, supportsLiveStream: false, supportsRecordingHistory: recordingEnabled)),
            .motionEvents(EventCapability())
        ]
        if includeDing {
            capabilities.append(.dingEvents(EventCapability()))
        }
        return makeDeviceDetailFixture(
            capabilities: capabilities,
            integrationID: "ring.main",
            metadata: metadata
        )
    }

    private func makeTinyCGImage() throws -> CGImage {
        let context = CGContext(
            data: nil,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        return try #require(context?.makeImage())
    }

    private func ringEvent(
        id: String,
        kind: String = "motion",
        occurredAt: Date? = nil,
        recordingStatus: String? = "ready"
    ) -> RingEventRecord {
        RingEventRecord(
            id: id,
            deviceNativeID: "camera-1",
            kind: kind,
            state: kind,
            occurredAt: occurredAt,
            recordingStatus: recordingStatus
        )
    }
}

private func waitForCondition(_ condition: @escaping () async -> Bool) async -> Bool {
    for _ in 0..<100 {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return false
}

private actor DelayedRecordingBackend: RingMediaBackend {
    private(set) var recordingCallCount = 0
    private(set) var recordingCancellationCount = 0

    func snapshot(deviceID: DeviceID) async throws -> Data {
        throw RingMediaFailure.unsupported
    }

    func eventHistory(deviceID: DeviceID, limit: Int) async throws -> [RingEventRecord] {
        []
    }

    func recordingURL(deviceID: DeviceID, dingID: String) async throws -> URL {
        recordingCallCount += 1
        return try await withTaskCancellationHandler {
            try await Task.sleep(nanoseconds: 10_000_000_000)
            return URL(string: "https://recordings.example.invalid/event-1.mp4")!
        } onCancel: {
            Task { await self.noteCancellation() }
        }
    }

    private func noteCancellation() {
        recordingCancellationCount += 1
    }
}
