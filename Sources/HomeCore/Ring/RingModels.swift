import Foundation

public enum RingError: Error, Equatable, Sendable, CustomStringConvertible {
    case missingSession
    case invalidUsernameOrPassword
    case invalidOneTimeCode
    case reauthenticationRequired
    case unauthorized
    case rateLimited(retryAfterSeconds: Int?)
    case api(String)
    case invalidResponse(String)

    public var description: String {
        switch self {
        case .missingSession: return "Ring authentication session is missing"
        case .invalidUsernameOrPassword: return "Ring username or password was rejected"
        case .invalidOneTimeCode: return "Ring verification code was rejected"
        case .reauthenticationRequired: return "Ring reauthentication is required"
        case .unauthorized: return "Ring access token was rejected"
        case .rateLimited(let seconds): return "Ring rate limited the request" + (seconds.map { " for \($0) seconds" } ?? "")
        case .api(let message): return message
        case .invalidResponse(let message): return message
        }
    }
}

public struct RingTokenSet: Hashable, Codable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date

    public init(accessToken: String, refreshToken: String, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    public func refreshDue(at date: Date) -> Bool {
        date.addingTimeInterval(60) >= expiresAt
    }
}

public struct RingStoredSession: Hashable, Codable, Sendable {
    public var hardwareID: String
    public var tokens: RingTokenSet
    public var username: String?

    public init(hardwareID: String, tokens: RingTokenSet, username: String? = nil) {
        self.hardwareID = hardwareID
        self.tokens = tokens
        self.username = username
    }
}

public enum RingLoginResult: Sendable {
    case authenticated(RingTokenSet)
    case needsOneTimeCode(prompt: String)
}

public struct RingEventRecord: Hashable, Codable, Sendable {
    public var id: String
    public var deviceNativeID: String
    public var kind: String
    public var state: String?
    public var occurredAt: Date?
    public var recordingStatus: String?

    public init(id: String, deviceNativeID: String, kind: String, state: String? = nil, occurredAt: Date? = nil, recordingStatus: String? = nil) {
        self.id = id
        self.deviceNativeID = deviceNativeID
        self.kind = kind
        self.state = state
        self.occurredAt = occurredAt
        self.recordingStatus = recordingStatus
    }
}
