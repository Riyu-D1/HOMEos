import CoreGraphics
import Foundation
import HomeCore

public extension Notification.Name {
    /// Posted when the kiosk ambient display engages. Ring live view must stop
    /// immediately rather than continuing to stream behind the dark overlay.
    static let homeosRingLiveStopRequested = Notification.Name("homeos.ring.liveView.stopRequested")
    /// Posted on UIKit memory warnings so media caches can evict.
    static let homeosMemoryWarning = Notification.Name("homeos.memoryWarning")
    /// Posted when a Ring live view starts so any recording playback stops
    /// before the stream begins (and vice versa).
    static let homeosRingLiveStarted = Notification.Name("homeos.ring.liveView.started")
}

/// Narrow adapter-specific Ring media surface used by the app-model layer.
///
/// This protocol deliberately exposes only the three media/history helper
/// operations documented in the frontend contract. It is not a device-write
/// path, and it never exposes credentials, persistence or adapter objects to
/// views. Production construction is confined to
/// `HomeControllerRingMediaBackend`; tests inject fakes.
public protocol RingMediaBackend: Sendable {
    func snapshot(deviceID: DeviceID) async throws -> Data
    func eventHistory(deviceID: DeviceID, limit: Int) async throws -> [RingEventRecord]
    func recordingURL(deviceID: DeviceID, dingID: String) async throws -> URL
}

/// Production bridge from the app-model media boundary to the documented
/// adapter-specific `RingAdapter` helpers. The concrete adapter lookup lives
/// here so SwiftUI and shell presentation code never receive an adapter.
public struct HomeControllerRingMediaBackend: RingMediaBackend {
    private let controller: HomeController

    public init(controller: HomeController) {
        self.controller = controller
    }

    public func snapshot(deviceID: DeviceID) async throws -> Data {
        try await ringAdapter(for: deviceID).snapshot(deviceID: deviceID)
    }

    public func eventHistory(deviceID: DeviceID, limit: Int) async throws -> [RingEventRecord] {
        try await ringAdapter(for: deviceID).eventHistory(deviceID: deviceID, limit: limit)
    }

    public func recordingURL(deviceID: DeviceID, dingID: String) async throws -> URL {
        try await ringAdapter(for: deviceID).recordingURL(deviceID: deviceID, dingID: dingID)
    }

    public func liveViewTicket(deviceID: DeviceID) async throws -> RingLiveViewTicket {
        try await ringAdapter(for: deviceID).liveViewTicket(deviceID: deviceID)
    }

    private func ringAdapter(for deviceID: DeviceID) async throws -> RingAdapter {
        guard let device = await controller.device(id: deviceID) else {
            throw HomeCoreError.deviceUnavailable("Unknown Ring device \(deviceID.rawValue)")
        }
        guard let adapter = await controller.adapter(id: device.integrationID) else {
            throw HomeCoreError.notConfigured("No adapter registered for \(device.integrationID.rawValue)")
        }
        guard let ring = adapter as? RingAdapter else {
            throw HomeCoreError.unsupported("Integration \(device.integrationID.rawValue) does not provide Ring media helpers")
        }
        return ring
    }
}

/// Structured media failure categories. They intentionally carry no underlying
/// error message: Ring responses can contain implementation detail or signed
/// media material, and normal UI copy is derived only from these categories.
public enum RingMediaFailure: Error, Equatable, Sendable {
    case cancelled
    case requestAlreadyInProgress
    case notConfigured
    case authenticationRequired
    case deviceUnavailable
    case unsupported
    /// Ring rejected media access. Depending on account/device state this can
    /// be a subscription, permission or encryption limitation; the backend does
    /// not currently provide a more precise trustworthy distinction.
    case accessRestricted
    case rateLimited(retryAfterSeconds: Int?)
    case connectionUnavailable
    case invalidMedia
    case recordingUnavailable
    case unknown
}

public enum RingMediaErrorMapper {
    public static func map(_ error: Error) -> RingMediaFailure {
        if let failure = error as? RingMediaFailure { return failure }
        if error is CancellationError { return .cancelled }
        if let urlError = error as? URLError, urlError.code == .cancelled { return .cancelled }

        if let ringError = error as? RingError {
            switch ringError {
            case .missingSession, .invalidUsernameOrPassword, .invalidOneTimeCode, .reauthenticationRequired, .unauthorized:
                return .authenticationRequired
            case .rateLimited(let retryAfterSeconds):
                return .rateLimited(retryAfterSeconds: retryAfterSeconds)
            case .api(let message), .invalidResponse(let message):
                return mapRingMessage(message)
            }
        }

        if let homeCoreError = error as? HomeCoreError {
            switch homeCoreError {
            case .notConfigured:
                return .notConfigured
            case .unsupported:
                return .unsupported
            case .authenticationRequired, .authenticationFailed:
                return .authenticationRequired
            case .network, .timeout:
                return .connectionUnavailable
            case .deviceUnavailable:
                return .deviceUnavailable
            case .invalidResponse:
                return .invalidMedia
            case .commandRejected:
                return .accessRestricted
            case .persistence:
                return .unknown
            }
        }

        if let httpError = error as? HTTPClientError {
            switch httpError {
            case .timeout, .transport:
                return .connectionUnavailable
            case .invalidURLResponse:
                return .unknown
            }
        }

        return .unknown
    }

    private static func mapRingMessage(_ message: String) -> RingMediaFailure {
        let lowercased = message.lowercased()
        if lowercased.contains("http 401") || lowercased.contains("unauthorized") {
            return .authenticationRequired
        }
        if lowercased.contains("http 404") {
            return .recordingUnavailable
        }
        if lowercased.contains("http 402") || lowercased.contains("http 403")
            || lowercased.contains("subscription") || lowercased.contains("payment required")
            || lowercased.contains("encrypt") || lowercased.contains("e2ee") {
            return .accessRestricted
        }
        if lowercased.contains("offline") {
            return .deviceUnavailable
        }
        if lowercased.contains("malformed") || lowercased.contains("invalid") {
            return .invalidMedia
        }
        return .unknown
    }
}

/// A decoded, already downsampled snapshot image. `CGImage` is immutable; the
/// unchecked sendable conformance is confined to this value object and never
/// implies mutable sharing. `decodedByteCost` is the conservative RGBA memory
/// estimate used by the bounded cache.
public struct RingSnapshotImage: Identifiable, Equatable, @unchecked Sendable {
    public let id: UUID
    public let deviceID: DeviceID
    public let image: CGImage
    public let width: Int
    public let height: Int
    public let maxPixelSize: Int
    public let fetchedAt: Date
    /// Identifies the exact compressed source fetch used for this decode. This
    /// is intentionally stronger than timestamp equality when two consumers
    /// share one network fetch and then decode one after another.
    public let sourceID: UUID
    public let decodedByteCost: Int

    public init(
        id: UUID = UUID(),
        deviceID: DeviceID,
        image: CGImage,
        maxPixelSize: Int,
        fetchedAt: Date,
        sourceID: UUID = UUID()
    ) {
        self.id = id
        self.deviceID = deviceID
        self.image = image
        self.width = image.width
        self.height = image.height
        self.maxPixelSize = maxPixelSize
        self.fetchedAt = fetchedAt
        self.sourceID = sourceID
        self.decodedByteCost = max(image.width * 4, image.bytesPerRow) * image.height
    }

    /// The image identity is the cache entry identity. Pixel data behind a
    /// `CGImage` is immutable, so equality by image-entry ID is stable for
    /// reducer/state comparisons without comparing large bitmap bytes.
    public static func == (lhs: RingSnapshotImage, rhs: RingSnapshotImage) -> Bool {
        lhs.id == rhs.id
            && lhs.deviceID == rhs.deviceID
            && lhs.width == rhs.width
            && lhs.height == rhs.height
            && lhs.maxPixelSize == rhs.maxPixelSize
            && lhs.fetchedAt == rhs.fetchedAt
            && lhs.sourceID == rhs.sourceID
            && lhs.decodedByteCost == rhs.decodedByteCost
    }
}

/// A bounded history result with explicit fetch time. Ring event records are
/// delayed cloud-history facts, not realtime push state.
public struct RingEventHistory: Equatable, Sendable {
    public var deviceID: DeviceID
    public var events: [RingEventRecord]
    public var limit: Int
    public var fetchedAt: Date

    public init(deviceID: DeviceID, events: [RingEventRecord], limit: Int, fetchedAt: Date) {
        self.deviceID = deviceID
        self.events = events
        self.limit = limit
        self.fetchedAt = fetchedAt
    }
}

/// Conservative recording-state classification. `.ready` means Ring reported a
/// ready recording; it is still not a guarantee that a signed playback URL or
/// the clip bytes will remain available when playback starts.
public enum RingRecordingAvailability: String, Equatable, Sendable {
    case unsupported
    case ready
    case processing
    case unavailable
    case unknown
}

public enum RingMediaEligibility {
    /// Prefer explicit integration-instance kind when shell presentation has
    /// it. The ID-prefix fallback exists only for direct/core callers because
    /// integration instance IDs are not guaranteed to remain human-readable.
    public static func isRingDevice(_ device: Device, explicitIntegrationKind: IntegrationKind? = nil) -> Bool {
        if let explicitIntegrationKind {
            return explicitIntegrationKind == .ring
        }
        let prefix = device.integrationID.rawValue.split(separator: ".").first.map(String.init) ?? device.integrationID.rawValue
        return IntegrationKind(rawValue: prefix) == .ring
    }

    public static func cameraCapability(for device: Device) -> CameraCapability? {
        guard let capability = device.capability(.camera), case .camera(let camera) = capability else {
            return nil
        }
        return camera
    }

    public static func supportsSnapshot(device: Device, explicitIntegrationKind: IntegrationKind? = nil) -> Bool {
        isRingDevice(device, explicitIntegrationKind: explicitIntegrationKind) && cameraCapability(for: device)?.supportsSnapshot == true
    }

    public static func supportsEventHistory(device: Device, explicitIntegrationKind: IntegrationKind? = nil) -> Bool {
        isRingDevice(device, explicitIntegrationKind: explicitIntegrationKind) && (device.supports(.motionEvents) || device.supports(.dingEvents))
    }

    public static func recordingAvailability(device: Device, event: RingEventRecord) -> RingRecordingAvailability {
        guard cameraCapability(for: device)?.supportsRecordingHistory == true else {
            return .unsupported
        }
        guard let rawStatus = event.recordingStatus?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawStatus.isEmpty else {
            return .unknown
        }
        let normalized = rawStatus.lowercased().replacingOccurrences(of: "-", with: "_")
        switch normalized {
        case "ready", "available", "complete", "completed":
            return .ready
        case "in_progress", "processing", "pending", "recording":
            return .processing
        case "failed", "expired", "deleted", "unavailable", "none", "not_ready", "disabled":
            return .unavailable
        default:
            return .unknown
        }
    }
}
