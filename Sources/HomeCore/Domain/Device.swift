import Foundation

public enum DeviceConnectivity: String, Codable, Sendable {
    case unknown
    case online
    case offline
    case degraded
}

public struct Device: Identifiable, Hashable, Codable, Sendable {
    public var id: DeviceID
    public var integrationID: IntegrationID
    public var nativeID: String
    public var roomID: RoomID?
    public var name: String
    public var manufacturer: String?
    public var model: String?
    public var firmwareVersion: String?
    public var hardwareVersion: String?
    public var capabilities: [Capability]
    public var state: DeviceState
    public var connectivity: DeviceConnectivity
    public var metadata: [String: String]

    public init(
        id: DeviceID,
        integrationID: IntegrationID,
        nativeID: String,
        roomID: RoomID? = nil,
        name: String,
        manufacturer: String? = nil,
        model: String? = nil,
        firmwareVersion: String? = nil,
        hardwareVersion: String? = nil,
        capabilities: [Capability],
        state: DeviceState = DeviceState(),
        connectivity: DeviceConnectivity = .unknown,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.integrationID = integrationID
        self.nativeID = nativeID
        self.roomID = roomID
        self.name = name
        self.manufacturer = manufacturer
        self.model = model
        self.firmwareVersion = firmwareVersion
        self.hardwareVersion = hardwareVersion
        self.capabilities = capabilities
        self.state = state
        self.connectivity = connectivity
        self.metadata = metadata
    }

    public func capability(_ kind: CapabilityKind) -> Capability? {
        capabilities.first { $0.kind == kind }
    }

    /// Metadata key an adapter sets when it lists a device it cannot control,
    /// with a short user-facing reason.
    public static let unsupportedReasonKey = "homeos.unsupportedReason"

    public func supports(_ kind: CapabilityKind) -> Bool {
        capability(kind) != nil
    }
}
