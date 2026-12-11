import Foundation

struct HiveTokenSet: Codable, Hashable, Sendable {
    var idToken: String
    var accessToken: String
    var refreshToken: String
    var expiresIn: TimeInterval
    var createdAt: Date

    init(idToken: String, accessToken: String, refreshToken: String, expiresIn: TimeInterval, createdAt: Date = Date()) {
        self.idToken = idToken
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
        self.createdAt = createdAt
    }

    func refreshDue(at date: Date = Date()) -> Bool {
        date >= createdAt.addingTimeInterval(expiresIn * 0.9)
    }
}

struct HiveDeviceCredentials: Codable, Hashable, Sendable {
    var deviceGroupKey: String
    var deviceKey: String
    var devicePassword: String

    init(deviceGroupKey: String, deviceKey: String, devicePassword: String) {
        self.deviceGroupKey = deviceGroupKey
        self.deviceKey = deviceKey
        self.devicePassword = devicePassword
    }
}

struct HiveStoredSession: Codable, Hashable, Sendable {
    var username: String
    var password: String
    var tokens: HiveTokenSet
    var deviceCredentials: HiveDeviceCredentials?

    init(username: String, password: String, tokens: HiveTokenSet, deviceCredentials: HiveDeviceCredentials? = nil) {
        self.username = username
        self.password = password
        self.tokens = tokens
        self.deviceCredentials = deviceCredentials
    }
}

struct HiveLoginConfiguration: Hashable, Sendable {
    var poolID: String
    var clientID: String
    var region: String
}

enum HiveError: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidUsername
    case invalidPassword
    case invalidOneTimeCode
    case invalidDeviceAuthentication
    case refreshTokenExpired
    case reauthenticationRequired
    case unauthorized
    case unsupportedChallenge(String)
    case missingAuthenticationResult
    case missingSession
    case api(String)
    case network(String)
    case invalidResponse(String)

    var description: String {
        switch self {
        case .invalidUsername: return "Hive username was not recognised"
        case .invalidPassword: return "Hive password was rejected"
        case .invalidOneTimeCode: return "Hive verification code was rejected"
        case .invalidDeviceAuthentication: return "Hive remembered-device authentication was rejected"
        case .refreshTokenExpired: return "Hive refresh token expired"
        case .reauthenticationRequired: return "Hive reauthentication is required"
        case .unauthorized: return "Hive token was rejected"
        case .unsupportedChallenge(let challenge): return "Unsupported Hive authentication challenge \(challenge)"
        case .missingAuthenticationResult: return "Hive authentication did not return tokens"
        case .missingSession: return "Hive authentication session is missing"
        case .api(let message): return "Hive API error: \(message)"
        case .network(let message): return "Hive network error: \(message)"
        case .invalidResponse(let message): return "Invalid Hive response: \(message)"
        }
    }
}

extension JSONValue {
    var hiveStringDictionary: [String: String] {
        guard let object = objectValue else { return [:] }
        var result: [String: String] = [:]
        for (key, value) in object {
            if let string = value.stringValue {
                result[key] = string
            }
        }
        return result
    }
}
