import Testing
import HomeCore
@testable import HOMEos

/// Pure reducer coverage: fake continuations drive every transition, with no
/// adapters, network or real credentials.
struct IntegrationAuthenticationReducerTests {

    private func flow(
        kind: IntegrationKind = .ring,
        method: IntegrationAuthenticationMethod? = nil
    ) -> IntegrationAuthenticationFlowState {
        IntegrationAuthenticationFlowState(
            integrationID: IntegrationAdapterFactory.canonicalInstanceID(for: kind),
            integrationName: IntegrationCatalog.displayName(for: kind),
            kind: kind,
            method: method
        )
    }

    @Test func usernamePasswordStartDoesNotAssumeOneTimeCode() {
        var state = flow(kind: .hive)
        state = IntegrationAuthenticationReducer.reduce(state, event: .started(method: .usernamePassword))

        #expect(state.method == .usernamePassword)
        #expect(state.phase == .credentialEntry(prompt: nil))
        #expect(!state.phase.showsOneTimeCodeEntry)
        #expect(state.statusCopy == "Enter the Hive account username and password.")
    }

    @Test func backendContinuationControlsOneTimeCodePrompt() {
        var state = flow(kind: .ring)
        state = IntegrationAuthenticationReducer.reduce(state, event: .started(method: .usernamePassword))
        state = IntegrationAuthenticationReducer.reduce(state, event: .credentialsSubmitted)
        #expect(state.phase == .authenticating(step: .initialCredentials))

        state = IntegrationAuthenticationReducer.reduce(
            state,
            event: .continuationReceived(.needsOneTimeCode(prompt: "Enter the Ring verification code"))
        )
        #expect(state.phase == .needsOneTimeCode(prompt: "Enter the Ring verification code"))
        #expect(state.phase.showsOneTimeCodeEntry)
        #expect(state.statusCopy == "Enter the Ring verification code")

        state = IntegrationAuthenticationReducer.reduce(state, event: .oneTimeCodeSubmitted)
        #expect(state.phase == .authenticating(step: .oneTimeCode))
        #expect(state.statusCopy == "Signing in to Ring…")

        state = IntegrationAuthenticationReducer.reduce(state, event: .continuationReceived(.authenticated))
        #expect(state.phase == .authenticated)
    }

    @Test func needsPasswordContinuationIsModelledExplicitly() {
        var state = flow(kind: .tapo)
        state = IntegrationAuthenticationReducer.reduce(state, event: .started(method: .usernamePassword))
        state = IntegrationAuthenticationReducer.reduce(state, event: .credentialsSubmitted)
        state = IntegrationAuthenticationReducer.reduce(
            state,
            event: .continuationReceived(.needsPassword(prompt: "Enter the TP-Link/Tapo account username and password"))
        )

        #expect(state.phase == .needsPassword(prompt: "Enter the TP-Link/Tapo account username and password"))
        #expect(state.phase.acceptsCredentialSubmission)
        #expect(!state.phase.acceptsOneTimeCodeSubmission)
    }

    @Test func ringRefreshTokenPathIsExplicitAndOtherKindsDoNotExposeIt() {
        #expect(IntegrationAuthenticationMethod.supportedMethods(for: .ring) == [.usernamePassword, .refreshToken])
        #expect(IntegrationAuthenticationMethod.supportedMethods(for: .tapo) == [.usernamePassword])
        #expect(IntegrationAuthenticationMethod.supportedMethods(for: .hive) == [.usernamePassword])

        var ring = flow(kind: .ring, method: .refreshToken)
        ring = IntegrationAuthenticationReducer.reduce(ring, event: .started(method: .refreshToken))
        #expect(ring.method == .refreshToken)
        #expect(ring.statusCopy == "Enter a current Ring refresh token.")

        var tapo = flow(kind: .tapo, method: .refreshToken)
        tapo = IntegrationAuthenticationReducer.reduce(tapo, event: .started(method: .refreshToken))
        #expect(tapo.method == .usernamePassword)

        var passwordRequested = flow(kind: .ring, method: .refreshToken)
        passwordRequested = IntegrationAuthenticationReducer.reduce(passwordRequested, event: .started(method: .refreshToken))
        passwordRequested = IntegrationAuthenticationReducer.reduce(passwordRequested, event: .credentialsSubmitted)
        passwordRequested = IntegrationAuthenticationReducer.reduce(
            passwordRequested,
            event: .continuationReceived(.needsPassword(prompt: "Enter the Ring account username and password"))
        )
        #expect(passwordRequested.method == .usernamePassword)
        #expect(passwordRequested.phase == .needsPassword(prompt: "Enter the Ring account username and password"))
    }

    @Test func failureCopyIsSanitizedAndDoesNotEchoSecretsOrEndpoints() {
        var state = flow(kind: .ring)
        state = IntegrationAuthenticationReducer.reduce(state, event: .started(method: .usernamePassword))
        state = IntegrationAuthenticationReducer.reduce(state, event: .credentialsSubmitted)
        state = IntegrationAuthenticationReducer.reduce(
            state,
            event: .continuationReceived(
                .failed(message: "Authentication failed for password swordfish with token abc123 at https://example.invalid/login")
            )
        )

        guard case .failed(let copy) = state.phase else {
            Issue.record("Expected a failed authentication phase")
            return
        }
        #expect(copy == "The Ring username or password wasn't accepted. Check the details and try again.")
        #expect(!copy.contains("swordfish"))
        #expect(!copy.contains("abc123"))
        #expect(!copy.contains("https://"))
        #expect(!String(describing: state).contains("swordfish"))
        #expect(!String(describing: state).contains("abc123"))
    }

    @Test func oneTimeCodeStepFailureUsesCodeSpecificSafeCopy() {
        var state = flow(kind: .ring)
        state = IntegrationAuthenticationReducer.reduce(state, event: .started(method: .usernamePassword))
        state = IntegrationAuthenticationReducer.reduce(state, event: .credentialsSubmitted)
        state = IntegrationAuthenticationReducer.reduce(
            state,
            event: .continuationReceived(.needsOneTimeCode(prompt: "Enter the Ring verification code"))
        )
        state = IntegrationAuthenticationReducer.reduce(state, event: .oneTimeCodeSubmitted)
        state = IntegrationAuthenticationReducer.reduce(
            state,
            event: .continuationReceived(.failed(message: "incorrect code"))
        )

        #expect(state.phase == .failed(message: "The verification code wasn't accepted. Check it and try again."))
    }

    @Test func refreshTokenFailureUsesTokenSpecificSafeCopy() {
        var state = flow(kind: .ring, method: .refreshToken)
        state = IntegrationAuthenticationReducer.reduce(state, event: .started(method: .refreshToken))
        state = IntegrationAuthenticationReducer.reduce(state, event: .credentialsSubmitted)
        state = IntegrationAuthenticationReducer.reduce(
            state,
            event: .submissionFailed(message: "invalid refresh token very-secret-token")
        )

        guard case .failed(let copy) = state.phase else {
            Issue.record("Expected a failed authentication phase")
            return
        }
        #expect(copy == "The Ring refresh token wasn't accepted. Enter a current token and try again.")
        #expect(!copy.contains("very-secret-token"))
    }

    @Test func cancellationAbandonsLateBackendContinuations() {
        var state = flow(kind: .hive)
        state = IntegrationAuthenticationReducer.reduce(state, event: .started(method: .usernamePassword))
        state = IntegrationAuthenticationReducer.reduce(state, event: .credentialsSubmitted)
        #expect(state.phase == .authenticating(step: .initialCredentials))

        state = IntegrationAuthenticationReducer.reduce(state, event: .cancelled)
        #expect(state.phase == .cancelled)
        #expect(state.statusCopy == "Sign-in cancelled.")

        state = IntegrationAuthenticationReducer.reduce(state, event: .continuationReceived(.authenticated))
        #expect(state.phase == .cancelled)
    }

    @Test func retryAfterFailureReturnsToCredentialEntry() {
        var state = flow(kind: .tapo)
        state = IntegrationAuthenticationReducer.reduce(state, event: .started(method: .usernamePassword))
        state = IntegrationAuthenticationReducer.reduce(state, event: .credentialsSubmitted)
        state = IntegrationAuthenticationReducer.reduce(state, event: .submissionFailed(message: "network offline"))
        #expect(state.phase == .failed(message: "HOMEos couldn't reach Tapo. Check the network connection and try again."))

        state = IntegrationAuthenticationReducer.reduce(state, event: .retryRequested)
        #expect(state.phase == .credentialEntry(prompt: nil))
    }

    @Test func secretStoreTracksOccupancyWithoutCopyingValuesIntoState() {
        let store = AuthenticationSecretStore()
        #expect(!store.occupancy.hasAnySecret)
        store.setSecret("dummy-password", for: .password)
        store.setSecret("000000", for: .oneTimeCode)
        store.setSecret("dummy-refresh-token", for: .refreshToken)
        #expect(store.occupancy.hasPassword)
        #expect(store.occupancy.hasOneTimeCode)
        #expect(store.occupancy.hasRefreshToken)

        store.clear(.oneTimeCode)
        #expect(!store.occupancy.hasOneTimeCode)
        store.clearAll()
        #expect(!store.occupancy.hasAnySecret)
        #expect(!String(describing: store).contains("dummy-password"))
        #expect(!String(describing: store).contains("dummy-refresh-token"))
    }
}
