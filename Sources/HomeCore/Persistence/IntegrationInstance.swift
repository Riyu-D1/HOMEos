import Foundation

public struct IntegrationInstance: Identifiable, Hashable, Codable, Sendable {
    public var id: IntegrationID
    public var kind: IntegrationKind
    public var displayName: String
    public var isEnabled: Bool
    public var config: [String: String]
    public var health: AdapterHealth
    public var updatedAt: Date

    public init(id: IntegrationID, kind: IntegrationKind, displayName: String, isEnabled: Bool = true, config: [String: String] = [:], health: AdapterHealth = .notConfigured, updatedAt: Date = Date()) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.isEnabled = isEnabled
        self.config = config
        self.health = health
        self.updatedAt = updatedAt
    }
}
