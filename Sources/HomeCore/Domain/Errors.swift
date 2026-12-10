import Foundation

public enum HomeCoreError: Error, Sendable, CustomStringConvertible {
    case notConfigured(String)
    case unsupported(String)
    case authenticationRequired(String)
    case authenticationFailed(String)
    case network(String)
    case timeout(String)
    case invalidResponse(String)
    case deviceUnavailable(String)
    case commandRejected(String)
    case persistence(String)
    case bridgeUnavailable(String)

    public var description: String {
        switch self {
        case .notConfigured(let message): return "Not configured: \(message)"
        case .unsupported(let message): return "Unsupported: \(message)"
        case .authenticationRequired(let message): return "Authentication required: \(message)"
        case .authenticationFailed(let message): return "Authentication failed: \(message)"
        case .network(let message): return "Network error: \(message)"
        case .timeout(let message): return "Timeout: \(message)"
        case .invalidResponse(let message): return "Invalid response: \(message)"
        case .deviceUnavailable(let message): return "Device unavailable: \(message)"
        case .commandRejected(let message): return "Command rejected: \(message)"
        case .persistence(let message): return "Persistence error: \(message)"
        case .bridgeUnavailable(let message): return "Bridge unavailable: \(message)"
        }
    }
}
