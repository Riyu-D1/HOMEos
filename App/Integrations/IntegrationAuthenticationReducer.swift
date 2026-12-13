import Foundation
import HomeCore

/// User-selectable interactive authentication inputs. Refresh-token entry is
/// exposed only where the backend protocol supports it (currently Ring).
enum IntegrationAuthenticationMethod: String, CaseIterable, Equatable, Sendable {
    case usernamePassword
    case refreshToken

    var title: String {
        switch self {
        case .usernamePassword: return "Username and password"
        case .refreshToken: return "Refresh token"
        }
    }

    static func supportedMethods(for kind: IntegrationKind) -> [IntegrationAuthenticationMethod] {
        switch kind {
        case .tapo, .hive:
            return [.usernamePassword]
        case .ring:
            return [.usernamePassword, .refreshToken]
        }
    }

    static func defaultMethod(for kind: IntegrationKind) -> IntegrationAuthenticationMethod {
        supportedMethods(for: kind)[0]
    }
}

/// Exact app-side mirror of the backend continuation cases. Mapping the cases
/// explicitly keeps the UI honest: it never assumes that a password challenge
/// or one-time-code challenge will or will not appear for a provider.
enum IntegrationAuthenticationContinuation: Equatable, Sendable {
    case authenticated
    case needsPassword(prompt: String)
    case needsOneTimeCode(prompt: String)
    case failed(message: String)

    init(_ backendContinuation: AuthenticationContinuation) {
        switch backendContinuation {
        case .authenticated:
            self = .authenticated
        case .needsPassword(let prompt):
            self = .needsPassword(prompt: prompt)
        case .needsOneTimeCode(let prompt):
            self = .needsOneTimeCode(prompt: prompt)
        case .failed(let message):
            self = .failed(message: message)
        }
    }
}

enum IntegrationAuthenticationSubmissionStep: Equatable, Sendable {
    case initialCredentials
    case password
    case oneTimeCode
}

/// The reducer-visible authentication phase. Input, in-progress and terminal
/// authentication state are separate from `AdapterHealthState` even though a
/// backend may also publish an `.authenticating` health value.
enum IntegrationAuthenticationPhase: Equatable, Sendable {
    case idle
    case credentialEntry(prompt: String?)
    case authenticating(step: IntegrationAuthenticationSubmissionStep)
    case needsPassword(prompt: String)
    case needsOneTimeCode(prompt: String)
    case authenticated
    case failed(message: String)
    case cancelled

    var isInProgress: Bool {
        switch self {
        case .credentialEntry, .authenticating, .needsPassword, .needsOneTimeCode:
            return true
        case .idle, .authenticated, .failed, .cancelled:
            return false
        }
    }

    /// Whether this transient flow state is still useful on an integration
    /// surface. Success is represented by backend health/start state instead
    /// of a permanent authentication badge.
    var isUserRelevant: Bool {
        switch self {
        case .idle, .authenticated:
            return false
        case .credentialEntry, .authenticating, .needsPassword, .needsOneTimeCode, .failed, .cancelled:
            return true
        }
    }

    var acceptsCredentialSubmission: Bool {
        switch self {
        case .credentialEntry, .needsPassword:
            return true
        case .idle, .authenticating, .needsOneTimeCode, .authenticated, .failed, .cancelled:
            return false
        }
    }

    var acceptsOneTimeCodeSubmission: Bool {
        if case .needsOneTimeCode = self { return true }
        return false
    }

    var showsOneTimeCodeEntry: Bool {
        switch self {
        case .needsOneTimeCode:
            return true
        case .authenticating(let step):
            return step == .oneTimeCode
        case .idle, .credentialEntry, .needsPassword, .authenticated, .failed, .cancelled:
            return false
        }
    }
}

/// Pure state for one interactive authentication flow. It intentionally stores
/// only non-secret UI state. Passwords, verification codes and refresh tokens
/// never appear here, so copying, diffing or describing this state cannot copy
/// a secret into product state snapshots.
struct IntegrationAuthenticationFlowState: Equatable, Identifiable, Sendable {
    var id: IntegrationID { integrationID }

    var integrationID: IntegrationID
    var integrationName: String
    var kind: IntegrationKind
    var method: IntegrationAuthenticationMethod
    var username: String
    var phase: IntegrationAuthenticationPhase

    init(
        integrationID: IntegrationID,
        integrationName: String,
        kind: IntegrationKind,
        method: IntegrationAuthenticationMethod? = nil,
        username: String = "",
        phase: IntegrationAuthenticationPhase = .idle
    ) {
        self.integrationID = integrationID
        self.integrationName = integrationName
        self.kind = kind
        self.method = method ?? IntegrationAuthenticationMethod.defaultMethod(for: kind)
        self.username = username
        self.phase = phase
    }

    var supportedMethods: [IntegrationAuthenticationMethod] {
        IntegrationAuthenticationMethod.supportedMethods(for: kind)
    }

    var statusCopy: String {
        switch phase {
        case .idle:
            return "Sign in to \(integrationName) when you're ready."
        case .credentialEntry(let prompt):
            return prompt ?? IntegrationAuthenticationCopy.initialInstructions(kind: kind, method: method)
        case .authenticating:
            return "Signing in to \(integrationName)…"
        case .needsPassword(let prompt):
            return prompt
        case .needsOneTimeCode(let prompt):
            return prompt
        case .authenticated:
            return "\(integrationName) is signed in."
        case .failed(let message):
            return message
        case .cancelled:
            return "Sign-in cancelled."
        }
    }
}

enum IntegrationAuthenticationEvent: Equatable, Sendable {
    case started(method: IntegrationAuthenticationMethod)
    case methodChanged(IntegrationAuthenticationMethod)
    case usernameChanged(String)
    case credentialsSubmitted
    case oneTimeCodeSubmitted
    case continuationReceived(IntegrationAuthenticationContinuation)
    case submissionFailed(message: String)
    case retryRequested
    case cancelled
    case reset
}

/// Pure continuation reducer. It has no adapter, network, task or secret
/// dependencies; tests can therefore drive every transition with fake
/// continuations.
enum IntegrationAuthenticationReducer {
    static func reduce(
        _ state: IntegrationAuthenticationFlowState,
        event: IntegrationAuthenticationEvent
    ) -> IntegrationAuthenticationFlowState {
        var next = state
        let activeSubmissionStep: IntegrationAuthenticationSubmissionStep?
        if case .authenticating(let step) = state.phase {
            activeSubmissionStep = step
        } else {
            activeSubmissionStep = nil
        }
        switch event {
        case .started(let method):
            if next.supportedMethods.contains(method) {
                next.method = method
            } else {
                next.method = IntegrationAuthenticationMethod.defaultMethod(for: next.kind)
            }
            next.phase = .credentialEntry(prompt: nil)

        case .methodChanged(let method):
            guard next.supportedMethods.contains(method) else { return next }
            switch next.phase {
            case .credentialEntry, .needsPassword:
                // Changing the input method chooses a fresh input form; a
                // password-specific backend prompt must not be applied to a
                // refresh-token field or vice versa.
                next.method = method
                next.phase = .credentialEntry(prompt: nil)
            case .idle, .authenticating, .needsOneTimeCode, .authenticated, .failed, .cancelled:
                return next
            }

        case .usernameChanged(let username):
            guard !isBackendSubmissionActive(next.phase) else { return next }
            next.username = username

        case .credentialsSubmitted:
            switch next.phase {
            case .credentialEntry:
                next.phase = .authenticating(step: .initialCredentials)
            case .needsPassword:
                next.phase = .authenticating(step: .password)
            case .idle, .authenticating, .needsOneTimeCode, .authenticated, .failed, .cancelled:
                return next
            }

        case .oneTimeCodeSubmitted:
            guard next.phase.acceptsOneTimeCodeSubmission else { return next }
            next.phase = .authenticating(step: .oneTimeCode)

        case .continuationReceived(let continuation):
            // Once cancelled, a late backend response belongs to the abandoned
            // attempt and must not resurrect or overwrite the cancellation.
            guard isBackendSubmissionActive(next.phase) else { return next }
            switch continuation {
            case .authenticated:
                next.phase = .authenticated
            case .needsPassword(let prompt):
                // The backend has explicitly requested password credentials.
                // Present that requested input rather than leaving a refresh-
                // token field visible merely because it was the previously
                // selected method. This is a response to the continuation, not
                // a hard-coded provider flow.
                if next.supportedMethods.contains(.usernamePassword) {
                    next.method = .usernamePassword
                }
                next.phase = .needsPassword(prompt: sanitizedPrompt(prompt))
            case .needsOneTimeCode(let prompt):
                next.phase = .needsOneTimeCode(prompt: sanitizedPrompt(prompt))
            case .failed(let message):
                next.phase = .failed(
                    message: IntegrationAuthenticationFailureCopy.message(
                        integrationName: next.integrationName,
                        kind: next.kind,
                        method: next.method,
                        rawMessage: message,
                        submissionStep: activeSubmissionStep
                    )
                )
            }

        case .submissionFailed(let message):
            guard isBackendSubmissionActive(next.phase) else { return next }
            next.phase = .failed(
                message: IntegrationAuthenticationFailureCopy.message(
                    integrationName: next.integrationName,
                    kind: next.kind,
                    method: next.method,
                    rawMessage: message,
                    submissionStep: activeSubmissionStep
                )
            )

        case .retryRequested:
            switch next.phase {
            case .failed, .cancelled:
                next.phase = .credentialEntry(prompt: nil)
            case .idle, .credentialEntry, .authenticating, .needsPassword, .needsOneTimeCode, .authenticated:
                return next
            }

        case .cancelled:
            if next.phase != .authenticated {
                next.phase = .cancelled
            }

        case .reset:
            next.phase = .idle
        }
        return next
    }

    private static func isBackendSubmissionActive(_ phase: IntegrationAuthenticationPhase) -> Bool {
        if case .authenticating = phase { return true }
        return false
    }

    private static func sanitizedPrompt(_ prompt: String) -> String {
        let singleLine = prompt
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return singleLine.isEmpty ? "Enter the requested sign-in information." : singleLine
    }
}

enum IntegrationAuthenticationCopy {
    static func initialInstructions(kind: IntegrationKind, method: IntegrationAuthenticationMethod) -> String {
        switch method {
        case .usernamePassword:
            switch kind {
            case .tapo:
                return "Enter the TP-Link/Tapo account username and password."
            case .hive:
                return "Enter the Hive account username and password."
            case .ring:
                return "Enter the Ring account username and password."
            }
        case .refreshToken:
            return "Enter a current Ring refresh token."
        }
    }
}

/// Safe, actionable authentication failure copy. The raw adapter/backend
/// message is used only for coarse classification and is never interpolated
/// into the result; consequently passwords, one-time codes, refresh tokens,
/// endpoint URLs and other sensitive substrings cannot be echoed by accident.
enum IntegrationAuthenticationFailureCopy {
    static func message(
        integrationName: String,
        kind: IntegrationKind,
        method: IntegrationAuthenticationMethod,
        rawMessage: String,
        submissionStep: IntegrationAuthenticationSubmissionStep? = nil
    ) -> String {
        let lowercased = rawMessage.lowercased()

        if kind == .tapo,
           lowercased.contains("no compatible") || lowercased.contains("no supported") || lowercased.contains("no tapo device") || lowercased.contains("no discovered") {
            return "No compatible Tapo device was found on this network. Connect this iPad to the same network and try again."
        }

        if lowercased.contains("unsupported") {
            return "This sign-in method isn't supported by HOMEos. Try another sign-in method."
        }

        if isNetworkFailure(lowercased) {
            return "HOMEos couldn't reach \(integrationName). Check the network connection and try again."
        }

        if isOneTimeCodeFailure(lowercased) {
            return "The verification code wasn't accepted. Check it and try again."
        }

        // Bare adapter messages such as "incorrect code" do not say OTP/MFA,
        // but the active submission step supplies that context truthfully.
        if submissionStep == .oneTimeCode,
           lowercased.contains("code") || isCredentialFailure(lowercased) {
            return "The verification code wasn't accepted. Check it and try again."
        }

        if method == .refreshToken, isCredentialFailure(lowercased) || lowercased.contains("token") || lowercased.contains("expired") {
            return "The Ring refresh token wasn't accepted. Enter a current token and try again."
        }

        if isCredentialFailure(lowercased) {
            return "The \(integrationName) username or password wasn't accepted. Check the details and try again."
        }

        switch method {
        case .usernamePassword:
            return "\(integrationName) sign-in didn't complete. Check the details and try again."
        case .refreshToken:
            return "Ring sign-in didn't complete. Check the refresh token and try again."
        }
    }

    private static func isNetworkFailure(_ lowercased: String) -> Bool {
        lowercased.contains("network") ||
        lowercased.contains("offline") ||
        lowercased.contains("timed out") ||
        lowercased.contains("timeout") ||
        lowercased.contains("could not connect") ||
        lowercased.contains("couldn't connect") ||
        lowercased.contains("internet")
    }

    private static func isCredentialFailure(_ lowercased: String) -> Bool {
        lowercased.contains("invalid credential") ||
        lowercased.contains("incorrect") ||
        lowercased.contains("unauthorized") ||
        lowercased.contains("forbidden") ||
        lowercased.contains("401") ||
        lowercased.contains("403") ||
        lowercased.contains("authentication failed") ||
        lowercased.contains("password") ||
        lowercased.contains("username")
    }

    private static func isOneTimeCodeFailure(_ lowercased: String) -> Bool {
        let mentionsCode = lowercased.contains("one-time") || lowercased.contains("one time") || lowercased.contains("verification code") || lowercased.contains("otp") || lowercased.contains("mfa")
        let negative = lowercased.contains("invalid") || lowercased.contains("incorrect") || lowercased.contains("wrong") || lowercased.contains("expired")
        return mentionsCode && negative
    }
}

enum AuthenticationSecretField: CaseIterable, Equatable, Sendable {
    case password
    case oneTimeCode
    case refreshToken
}

/// Test-visible occupancy flags only. The secret values themselves remain
/// private to `AuthenticationSecretStore`.
struct AuthenticationSecretOccupancy: Equatable, Sendable {
    var hasPassword: Bool
    var hasOneTimeCode: Bool
    var hasRefreshToken: Bool

    var hasAnySecret: Bool {
        hasPassword || hasOneTimeCode || hasRefreshToken
    }
}

/// Short-lived in-memory holder for secure-field input. It is not a state
/// snapshot, does not conform to `CustomStringConvertible`, never writes to
/// disk and exposes values only to the coordinator at the moment an
/// authentication input is constructed. Values are cleared on submission,
/// method changes, success, failure, cancellation and dismissal.
final class AuthenticationSecretStore {
    private var values: [AuthenticationSecretField: String] = [:]

    var occupancy: AuthenticationSecretOccupancy {
        AuthenticationSecretOccupancy(
            hasPassword: isOccupied(.password),
            hasOneTimeCode: isOccupied(.oneTimeCode),
            hasRefreshToken: isOccupied(.refreshToken)
        )
    }

    func setSecret(_ value: String, for field: AuthenticationSecretField) {
        if value.isEmpty {
            values.removeValue(forKey: field)
        } else {
            values[field] = value
        }
    }

    func secret(for field: AuthenticationSecretField) -> String? {
        values[field]
    }

    func isEmpty(for field: AuthenticationSecretField) -> Bool {
        !isOccupied(field)
    }

    func clear(_ field: AuthenticationSecretField) {
        values.removeValue(forKey: field)
    }

    func clearAll() {
        values.removeAll()
    }

    private func isOccupied(_ field: AuthenticationSecretField) -> Bool {
        values[field]?.isEmpty == false
    }
}
