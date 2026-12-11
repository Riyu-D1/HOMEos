import Foundation

public struct CredentialKey: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public var description: String { rawValue }

    public static func integration(_ integration: IntegrationKind, account: String, kind: String) -> CredentialKey {
        CredentialKey(rawValue: "homeos.\(integration.rawValue).\(account).\(kind)")
    }
}

public enum CredentialStoreError: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidKey
    case encodingFailed
    case keychain(OSStatus)

    public var description: String {
        switch self {
        case .invalidKey: return "Invalid credential key"
        case .encodingFailed: return "Unable to encode credential"
        case .keychain(let status): return "Keychain error \(status)"
        }
    }
}

public protocol CredentialStore: Sendable {
    func secret(for key: CredentialKey) async throws -> Data?
    func setSecret(_ data: Data?, for key: CredentialKey) async throws
}

public extension CredentialStore {
    func value<T: Codable>(for key: CredentialKey, as type: T.Type = T.self) async throws -> T? {
        guard let data = try await secret(for: key) else { return nil }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func setValue<T: Codable>(_ value: T?, for key: CredentialKey) async throws {
        guard let value else {
            try await setSecret(nil, for: key)
            return
        }
        let data = try JSONEncoder().encode(value)
        try await setSecret(data, for: key)
    }
}

public actor InMemoryCredentialStore: CredentialStore {
    private var storage: [CredentialKey: Data] = [:]

    public init() {}

    public func secret(for key: CredentialKey) async throws -> Data? {
        storage[key]
    }

    public func setSecret(_ data: Data?, for key: CredentialKey) async throws {
        storage[key] = data
    }

    public func clear() {
        storage.removeAll()
    }
}
