import Foundation

public enum AdapterHealthState: String, Codable, Sendable {
    case notConfigured
    case authenticating
    case needsAuthentication
    case ready
    case degraded
    case offline
    case unsupported
}

public struct AdapterHealth: Hashable, Codable, Sendable {
    public var state: AdapterHealthState
    public var message: String?
    public var retryAt: Date?
    public var updatedAt: Date
    public var affectedCapabilities: [CapabilityKind]
    public var tapoDiscoveryIssues: [String]?

    public init(state: AdapterHealthState, message: String? = nil, retryAt: Date? = nil, updatedAt: Date = Date(), affectedCapabilities: [CapabilityKind] = [], tapoDiscoveryIssues: [String]? = nil) {
        self.state = state
        self.message = message
        self.retryAt = retryAt
        self.updatedAt = updatedAt
        self.affectedCapabilities = affectedCapabilities
        self.tapoDiscoveryIssues = tapoDiscoveryIssues
    }

    public static let notConfigured = AdapterHealth(state: .notConfigured)
}

public protocol IntegrationAdapter: Sendable {
    var integrationID: IntegrationID { get }
    var kind: IntegrationKind { get }
    var isStarted: Bool { get async }
    var healthSnapshot: AdapterHealth { get async }

    /// Starts polling and performs the adapter's initial sync when transitioning from stopped to started.
    func start() async throws
    func stop() async
    func discoverDevices() async throws -> [Device]
    func refreshAll() async throws
    func refresh(deviceID: DeviceID) async throws
    func execute(_ command: DeviceCommand, on deviceID: DeviceID) async throws -> CommandResult
    func eventStream() -> AsyncStream<AdapterEvent>
    func healthStream() -> AsyncStream<AdapterHealth>
}

public protocol InteractiveAuthenticatingAdapter: IntegrationAdapter {
    func beginAuthentication(_ input: AuthenticationInput) async throws -> AuthenticationContinuation
    func continueAuthentication(_ input: AuthenticationInput) async throws -> AuthenticationContinuation
    func cancelAuthentication() async
}

public protocol SigningOutAdapter: IntegrationAdapter {
    func signOut() async throws
}
