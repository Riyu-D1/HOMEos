import Foundation

public struct LoadingState: Hashable, Codable, Sendable {
    public var refreshingIntegrationIDs: Set<IntegrationID>
    public var executingDeviceIDs: Set<DeviceID>

    public init(refreshingIntegrationIDs: Set<IntegrationID> = [], executingDeviceIDs: Set<DeviceID> = []) {
        self.refreshingIntegrationIDs = refreshingIntegrationIDs
        self.executingDeviceIDs = executingDeviceIDs
    }

    public var isBusy: Bool {
        !refreshingIntegrationIDs.isEmpty || !executingDeviceIDs.isEmpty
    }
}
