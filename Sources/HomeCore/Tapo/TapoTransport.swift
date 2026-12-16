import Foundation

enum TapoTransportError: Error, Sendable, CustomStringConvertible {
    case authentication(code: Int?, message: String)
    case retryable(String)
    case timeout(String)
    case deviceError(code: Int, message: String)
    case transport(String)
    case invalidResponse(String)
    case unsupported(String)

    var description: String {
        switch self {
        case .authentication(_, let message): return "Authentication failed: \(message)"
        case .retryable(let message): return "Retryable transport error: \(message)"
        case .timeout(let message): return "Timeout: \(message)"
        case .deviceError(let code, let message): return "Device error \(code): \(message)"
        case .transport(let message): return "Transport error: \(message)"
        case .invalidResponse(let message): return "Invalid response: \(message)"
        case .unsupported(let message): return "Unsupported: \(message)"
        }
    }
}

protocol TapoTransport: Sendable {
    var host: String { get }
    func send(_ plaintext: String) async throws -> JSONValue
    func reset() async
}

enum TapoSmartErrorCode {
    static let success = 0
    static let sessionTimeout = 9999
    static let httpTransportFailed = 1112
    static let loginFailed = 1111
    static let handshakeFailed = 1100
    static let transportUnknownCredentials = 1003
    static let transportNotAvailable = 1002
    static let commonFailed = -1
    static let unspecific = -1001
    static let jsonDecodeFail = -1003
    static let aesDecodeFail = -1005
    static let loginError = -1501
    static let sessionExpired = -40401
    static let homekitLoginFail = -40412
    static let invalidNonce = -40413
    static let internalUnknown = -100000
    static let tpapAuthAttemptsLimit = -2101
    static let tpapCredentials = -2203

    static let retryable: Set<Int> = [
        transportNotAvailable,
        httpTransportFailed,
        unspecific,
        sessionTimeout,
        sessionExpired,
        invalidNonce
    ]

    static let authentication: Set<Int> = [
        loginError,
        loginFailed,
        aesDecodeFail,
        handshakeFailed,
        transportUnknownCredentials,
        homekitLoginFail,
        tpapAuthAttemptsLimit,
        tpapCredentials
    ]
}

enum TapoTransportErrorMapper {
    static func error(for code: Int, context: String) -> Error? {
        guard code != TapoSmartErrorCode.success else { return nil }
        let message = "\(context): error code \(code)"
        if TapoSmartErrorCode.retryable.contains(code) {
            return TapoTransportError.retryable(message)
        }
        if TapoSmartErrorCode.authentication.contains(code) {
            return TapoTransportError.authentication(code: code, message: message)
        }
        return TapoTransportError.deviceError(code: code, message: message)
    }

    static func validateResponse(_ response: JSONValue, context: String) throws {
        guard let code = response["error_code"]?.intValue else {
            throw TapoTransportError.invalidResponse("\(context): missing error_code")
        }
        if let error = error(for: code, context: context) {
            throw error
        }
    }
}

enum TapoHTTP {
    static func cookies(from headers: [String: String]) -> [String: String] {
        guard let header = headers["set-cookie"] else { return [:] }
        var cookies: [String: String] = [:]
        for part in header.split(separator: ";") {
            let pieces = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pieces.count == 2 {
                cookies[pieces[0]] = pieces[1]
            }
        }
        return cookies
    }

    static func cookieHeader(_ cookies: [String: String]) -> String? {
        guard !cookies.isEmpty else { return nil }
        return cookies.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "; ")
    }
}
