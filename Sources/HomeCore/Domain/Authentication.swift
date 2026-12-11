import Foundation

public enum AuthenticationInput: Sendable {
    case usernamePassword(username: String, password: String)
    case oneTimeCode(String)
    case refreshToken(String)
    case cancel
}

public enum AuthenticationContinuation: Sendable {
    case authenticated
    case needsPassword(prompt: String)
    case needsOneTimeCode(prompt: String)
    case failed(message: String)
}
