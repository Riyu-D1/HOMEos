import Foundation

public enum HomeEventKind: String, Codable, Sendable {
    case deviceAdded
    case deviceUpdated
    case deviceRemoved
    case deviceStateChanged
    case adapterHealthChanged
    case integrationAdded
    case integrationUpdated
    case integrationRemoved
    case roomAdded
    case roomUpdated
    case roomRemoved
    case loadingStateChanged
    case commandAccepted
    case commandCompleted
    case commandFailed
    case ringMotion
    case ringDing
    case cameraSnapshotAvailable
    case cameraStreamChanged
    case aiConfirmationRequested
    case aiConfirmationApproved
    case aiConfirmationRejected
    case aiConfirmationExpired
    case diagnostic
}

public struct HomeEvent: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var kind: HomeEventKind
    public var integrationID: IntegrationID?
    public var deviceID: DeviceID?
    public var occurredAt: Date
    public var summary: String
    public var payload: [String: StateValue]

    public init(id: UUID = UUID(), kind: HomeEventKind, integrationID: IntegrationID? = nil, deviceID: DeviceID? = nil, occurredAt: Date = Date(), summary: String, payload: [String: StateValue] = [:]) {
        self.id = id
        self.kind = kind
        self.integrationID = integrationID
        self.deviceID = deviceID
        self.occurredAt = occurredAt
        self.summary = summary
        self.payload = payload
    }
}

public enum AdapterEvent: Sendable {
    case devicesChanged([Device])
    case deviceStateChanged(Device)
    case homeEvent(HomeEvent)
}
