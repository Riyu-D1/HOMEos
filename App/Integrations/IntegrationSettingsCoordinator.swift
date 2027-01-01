import Foundation
import SwiftUI
import HomeCore

/// App-side coordinator for integration settings and interactive
/// authentication. It is deliberately shell-agnostic: a later navigation/shell
/// PR owns event-stream wiring and scene placement, while this coordinator
/// already exposes snapshot loading, callbacks and injectable backend behavior.
///
/// Secrets never enter the published value types. They live only in
/// `AuthenticationSecretStore` for the active input/attempt and are cleared on
/// submission, cancellation, failure, success and dismissal.
@MainActor
final class IntegrationSettingsCoordinator: ObservableObject {
    @Published private(set) var integrations: [IntegrationInstance] = []
    @Published private(set) var adapterHealth: [IntegrationID: AdapterHealth] = [:]
    @Published private(set) var operationStates: [IntegrationID: IntegrationOperationState] = [:]
    @Published private(set) var authenticationStates: [IntegrationID: IntegrationAuthenticationFlowState] = [:]
    @Published private(set) var activeAuthentication: IntegrationAuthenticationFlowState?
    @Published private(set) var removalConfirmationState: IntegrationRemovalConfirmationState = .idle
    @Published private(set) var operationAlert: IntegrationOperationAlert?
    @Published private(set) var isLoading = false

    /// Short-lived secure-field storage. The store itself is internal for
    /// occupancy testing; its secret values remain private to the store and
    /// are consumed only when constructing `AuthenticationInput`.
    let secretStore = AuthenticationSecretStore()

    private let backend: any IntegrationSettingsBackend
    private var authenticationGenerations: [IntegrationID: UInt64] = [:]
    private var backendCancellationsInProgress: Set<IntegrationID> = []
    private var reloadGeneration: UInt64 = 0
    /// Invoked after a successful sign-out/removal so app-owned media caches
    /// (Ring snapshots/recordings/history) can be purged with the account.
    var onIntegrationSignedOut: ((IntegrationID, IntegrationKind) async -> Void)?

    init(backend: any IntegrationSettingsBackend) {
        self.backend = backend
    }

    // MARK: - Snapshot and presentation inputs

    func reload() async {
        // Snapshot reads are two independent async hops. Generation checking
        // prevents an older overlapping reload from overwriting a newer snapshot
        // when backend state changes between those hops.
        reloadGeneration &+= 1
        let generation = reloadGeneration
        isLoading = true
        let loadedIntegrations = await backend.integrations()
        let loadedHealth = await backend.adapterHealth()
        guard generation == reloadGeneration else { return }
        integrations = loadedIntegrations
        adapterHealth = loadedHealth
        isLoading = false
    }

    var listViewState: IntegrationListViewState {
        IntegrationPresentationFactory.listViewState(
            integrations: integrations,
            healthByID: adapterHealth,
            operationStates: operationStates,
            authenticationStates: authenticationStates
        )
    }

    func detailViewState(for id: IntegrationID, showsDiagnosticsAction: Bool = false) -> IntegrationDetailViewState? {
        guard let integration = integrations.first(where: { $0.id == id }) else { return nil }
        return IntegrationPresentationFactory.detailViewState(
            integration: integration,
            healthByID: adapterHealth,
            operationState: operationStates[id] ?? IntegrationOperationState(),
            authenticationState: authenticationStates[id],
            showsDiagnosticsAction: showsDiagnosticsAction
        )
    }

    /// Resolves the Hive Holiday-mode backend for one integration. Lives on
    /// the coordinator so the detail view never reaches into the backend
    /// object or an adapter cast itself.
    func hiveHolidayBackend(for id: IntegrationID) async -> (any HiveHolidayModeBackend)? {
        do {
            return try await backend.hiveHolidayBackend(id: id)
        } catch {
            return nil
        }
    }

    // MARK: - Authentication input bindings

    var authenticationUsernameBinding: Binding<String> {
        Binding(
            get: { self.activeAuthentication?.username ?? "" },
            set: { self.updateAuthenticationUsername($0) }
        )
    }

    func authenticationSecretBinding(for field: AuthenticationSecretField) -> Binding<String> {
        Binding(
            get: { self.secretStore.secret(for: field) ?? "" },
            set: { value in
                // The secret store is deliberately not @Published, so the view
                // must be told when a field becomes empty/non-empty; otherwise
                // the Sign in button keeps a stale disabled state.
                let wasEmpty = self.secretStore.isEmpty(for: field)
                self.secretStore.setSecret(value, for: field)
                if wasEmpty != self.secretStore.isEmpty(for: field) {
                    self.objectWillChange.send()
                }
            }
        )
    }

    /// Sheet-ready presentation binding for the single active authentication
    /// flow. SwiftUI/programmatic dismissal is routed through
    /// `dismissAuthentication()` rather than merely dropping the value, so a
    /// swipe cannot strand secrets or an in-flight backend continuation.
    var authenticationPresentationBinding: Binding<IntegrationAuthenticationFlowState?> {
        Binding(
            get: { self.activeAuthentication },
            set: { newValue in
                if newValue == nil {
                    self.dismissAuthentication()
                }
            }
        )
    }

    var canSubmitAuthenticationCredentials: Bool {
        guard let state = activeAuthentication, state.phase.acceptsCredentialSubmission else { return false }
        switch state.method {
        case .usernamePassword:
            return !state.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !secretStore.isEmpty(for: .password)
        case .refreshToken:
            return !secretStore.isEmpty(for: .refreshToken)
        }
    }

    var canSubmitOneTimeCode: Bool {
        guard let state = activeAuthentication, state.phase.acceptsOneTimeCodeSubmission else { return false }
        return !secretStore.isEmpty(for: .oneTimeCode)
    }

    // MARK: - Authentication flow

    func startAuthentication(for integrationID: IntegrationID, method requestedMethod: IntegrationAuthenticationMethod? = nil) {
        // Never silently replace a live attempt: doing so could leave an
        // in-flight backend flow able to store credentials after the user has
        // mentally abandoned it. The caller must cancel/dismiss the active
        // flow first. Terminal sheets may be replaced normally.
        if activeAuthentication?.phase.isInProgress == true { return }
        if backendCancellationsInProgress.contains(integrationID) { return }
        guard let integration = integrations.first(where: { $0.id == integrationID }) else { return }
        let method = requestedMethod ?? IntegrationAuthenticationMethod.defaultMethod(for: integration.kind)
        bumpAuthenticationGeneration(for: integrationID)
        secretStore.clearAll()
        let initial = IntegrationAuthenticationFlowState(
            integrationID: integration.id,
            integrationName: displayName(for: integration),
            kind: integration.kind,
            method: method
        )
        publishAuthentication(
            IntegrationAuthenticationReducer.reduce(initial, event: .started(method: method))
        )
    }

    func selectAuthenticationMethod(_ method: IntegrationAuthenticationMethod) {
        guard let current = activeAuthentication else { return }
        secretStore.clearAll()
        publishAuthentication(
            IntegrationAuthenticationReducer.reduce(current, event: .methodChanged(method))
        )
    }

    func updateAuthenticationUsername(_ username: String) {
        guard let current = activeAuthentication else { return }
        publishAuthentication(
            IntegrationAuthenticationReducer.reduce(current, event: .usernameChanged(username))
        )
    }

    func submitAuthenticationCredentials() async {
        guard let current = activeAuthentication, canSubmitAuthenticationCredentials else { return }
        let integrationID = current.integrationID
        let generation = authenticationGenerations[integrationID] ?? 0

        let input: AuthenticationInput
        switch current.method {
        case .usernamePassword:
            guard let password = secretStore.secret(for: .password) else { return }
            input = .usernamePassword(
                username: current.username.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password
            )
            secretStore.clear(.password)
        case .refreshToken:
            guard let token = secretStore.secret(for: .refreshToken) else { return }
            input = .refreshToken(token.trimmingCharacters(in: .whitespacesAndNewlines))
            secretStore.clear(.refreshToken)
        }

        let submitting = IntegrationAuthenticationReducer.reduce(current, event: .credentialsSubmitted)
        publishAuthentication(submitting)

        do {
            let continuation = try await backend.beginAuthentication(id: integrationID, input: input)
            guard isCurrentAuthentication(integrationID: integrationID, generation: generation) else { return }
            let mapped = IntegrationAuthenticationContinuation(continuation)
            let next = IntegrationAuthenticationReducer.reduce(submitting, event: .continuationReceived(mapped))
            secretStore.clearAll()
            publishAuthentication(next)
            if case .authenticated = mapped {
                await finishSuccessfulAuthentication(integrationID: integrationID, integrationName: next.integrationName)
            }
        } catch {
            guard isCurrentAuthentication(integrationID: integrationID, generation: generation) else { return }
            secretStore.clearAll()
            publishAuthentication(
                IntegrationAuthenticationReducer.reduce(
                    submitting,
                    event: .submissionFailed(message: String(describing: error))
                )
            )
        }
    }

    func submitOneTimeCode() async {
        guard let current = activeAuthentication, canSubmitOneTimeCode else { return }
        let integrationID = current.integrationID
        let generation = authenticationGenerations[integrationID] ?? 0
        guard let code = secretStore.secret(for: .oneTimeCode) else { return }
        secretStore.clear(.oneTimeCode)

        let submitting = IntegrationAuthenticationReducer.reduce(current, event: .oneTimeCodeSubmitted)
        publishAuthentication(submitting)

        do {
            let continuation = try await backend.continueAuthentication(id: integrationID, input: .oneTimeCode(code))
            guard isCurrentAuthentication(integrationID: integrationID, generation: generation) else { return }
            let mapped = IntegrationAuthenticationContinuation(continuation)
            let next = IntegrationAuthenticationReducer.reduce(submitting, event: .continuationReceived(mapped))
            secretStore.clearAll()
            publishAuthentication(next)
            if case .authenticated = mapped {
                await finishSuccessfulAuthentication(integrationID: integrationID, integrationName: next.integrationName)
            }
        } catch {
            guard isCurrentAuthentication(integrationID: integrationID, generation: generation) else { return }
            secretStore.clearAll()
            publishAuthentication(
                IntegrationAuthenticationReducer.reduce(
                    submitting,
                    event: .submissionFailed(message: String(describing: error))
                )
            )
        }
    }

    func retryAuthentication() {
        guard let current = activeAuthentication else { return }
        bumpAuthenticationGeneration(for: current.integrationID)
        secretStore.clearAll()
        publishAuthentication(
            IntegrationAuthenticationReducer.reduce(current, event: .retryRequested)
        )
    }

    func cancelAuthentication() async {
        guard let current = activeAuthentication else { return }
        // A local credential-entry form that was never submitted has no
        // backend authentication session to abandon. Calling adapter cancel in
        // that case could incorrectly turn an existing healthy integration
        // into needs-authentication, so only continuations that represent a
        // started backend flow are cancelled through the backend.
        let backendFlowWasStarted: Bool
        switch current.phase {
        case .authenticating, .needsPassword, .needsOneTimeCode:
            backendFlowWasStarted = true
        case .idle, .credentialEntry, .authenticated, .failed, .cancelled:
            backendFlowWasStarted = false
        }

        secretStore.clearAll()
        bumpAuthenticationGeneration(for: current.integrationID)
        publishAuthentication(
            IntegrationAuthenticationReducer.reduce(current, event: .cancelled)
        )
        // Cancellation is an immediate dismissal action. Keep the terminal
        // state in the per-integration authentication copy, but do not make
        // the user acknowledge a second Done step in the sheet.
        activeAuthentication = nil
        if backendFlowWasStarted {
            backendCancellationsInProgress.insert(current.integrationID)
            defer { backendCancellationsInProgress.remove(current.integrationID) }
            await backend.cancelAuthentication(id: current.integrationID)
        }
        await reload()
    }

    /// Handles a user or sheet dismissal request. Terminal flows close
    /// immediately; non-terminal flows are routed through the same backend
    /// cancellation and secret-clearing path as the explicit Cancel control.
    /// A shell should use this for sheet `onDismiss`/binding dismissal rather
    /// than merely dropping the view, so a swipe cannot leave live secrets or
    /// an abandoned backend continuation behind.
    func dismissAuthentication() {
        guard let current = activeAuthentication else { return }
        switch current.phase {
        case .authenticated, .failed, .cancelled:
            secretStore.clearAll()
            activeAuthentication = nil
        case .idle, .credentialEntry, .authenticating, .needsPassword, .needsOneTimeCode:
            Task {
                await self.cancelAuthentication()
            }
        }
    }

    // MARK: - Configuration and routine actions

    func addIntegration(kind: IntegrationKind) async {
        guard IntegrationCatalog.availableKinds(existingIntegrations: integrations).contains(kind) else { return }
        let name = IntegrationCatalog.displayName(for: kind)
        do {
            let integrationID = try await backend.configureIntegration(kind)
            await reload()
            startAuthentication(for: integrationID)
        } catch {
            operationAlert = IntegrationOperationAlert(operation: .add, integrationName: name)
        }
    }

    func refreshIntegration(id integrationID: IntegrationID) async {
        guard let integration = integrations.first(where: { $0.id == integrationID }) else { return }
        let health = adapterHealth[integrationID] ?? integration.health
        let operationState = operationStates[integrationID] ?? IntegrationOperationState()
        let availability = IntegrationActionGating.availability(
            integration: integration,
            health: health,
            operationState: operationState,
            authenticationIsActive: authenticationStates[integrationID]?.phase.isInProgress == true
        )
        guard availability.canRefresh else { return }

        operationStates[integrationID, default: IntegrationOperationState()].isRefreshing = true
        defer { operationStates[integrationID]?.isRefreshing = false }
        do {
            try await backend.refreshIntegration(id: integrationID)
        } catch {
            operationAlert = IntegrationOperationAlert(operation: .refresh, integrationName: displayName(for: integration))
        }
        await reload()
    }

    func addTapoManualHost(id: IntegrationID, host: String) async {
        guard TapoAdapter.isValidManualIPv4(host),
              let state = detailViewState(for: id), state.kind == .tapo else { return }
        operationStates[id, default: IntegrationOperationState()].isRefreshing = true
        defer { operationStates[id]?.isRefreshing = false }
        do {
            try await backend.addTapoManualHost(id: id, host: host)
        } catch {
            operationAlert = IntegrationOperationAlert(operation: .refresh, integrationName: "Tapo")
        }
        await reload()
    }

    /// Removes one saved Tapo address. Destructive only for discovery — no
    /// device state or command is touched — so it reloads through the backend
    /// and surfaces a failure alert instead of silently dropping the address.
    func removeTapoHost(id: IntegrationID, host: String) async {
        guard let state = detailViewState(for: id), state.kind == .tapo else { return }
        operationStates[id, default: IntegrationOperationState()].isRefreshing = true
        defer { operationStates[id]?.isRefreshing = false }
        do {
            try await backend.removeTapoHost(id: id, host: host)
        } catch {
            operationAlert = IntegrationOperationAlert(operation: .refresh, integrationName: "Tapo")
        }
        await reload()
    }

    func signOutIntegration(id integrationID: IntegrationID) async {
        guard let integration = integrations.first(where: { $0.id == integrationID }) else { return }
        let health = adapterHealth[integrationID] ?? integration.health
        let operationState = operationStates[integrationID] ?? IntegrationOperationState()
        let availability = IntegrationActionGating.availability(
            integration: integration,
            health: health,
            operationState: operationState,
            authenticationIsActive: authenticationStates[integrationID]?.phase.isInProgress == true
        )
        guard availability.canSignOut else { return }

        operationStates[integrationID, default: IntegrationOperationState()].isSigningOut = true
        defer { operationStates[integrationID]?.isSigningOut = false }
        do {
            try await backend.signOutIntegration(id: integrationID)
            if let onIntegrationSignedOut {
                await onIntegrationSignedOut(integrationID, integration.kind)
            }
        } catch {
            // Sign-out is only reported as failed here; the adapter's health
            // and the alert both stay truthful about the stored session.
            operationAlert = IntegrationOperationAlert(operation: .signOut, integrationName: displayName(for: integration))
        }
        await reload()
    }

    // MARK: - Explicit destructive removal staging

    func requestRemoveIntegration(id integrationID: IntegrationID) {
        guard let integration = integrations.first(where: { $0.id == integrationID }) else { return }
        let health = adapterHealth[integrationID] ?? integration.health
        let operationState = operationStates[integrationID] ?? IntegrationOperationState()
        let availability = IntegrationActionGating.availability(
            integration: integration,
            health: health,
            operationState: operationState,
            authenticationIsActive: authenticationStates[integrationID]?.phase.isInProgress == true
        )
        guard availability.canRemove else { return }
        removalConfirmationState = IntegrationRemovalConfirmationReducer.reduce(
            removalConfirmationState,
            event: .requested(
                integrationID: integrationID,
                integrationName: displayName(for: integration)
            )
        )
    }

    func cancelRemoveIntegration() {
        removalConfirmationState = IntegrationRemovalConfirmationReducer.reduce(
            removalConfirmationState,
            event: .cancelled
        )
    }

    /// The only coordinator path that calls backend removal. Because the
    /// reducer requires an awaiting confirmation before `.confirmed` has any
    /// effect, callers cannot bypass the destructive confirmation copy.
    func confirmRemoveIntegration() async {
        guard case .awaitingConfirmation(let confirmation) = removalConfirmationState else { return }
        removalConfirmationState = IntegrationRemovalConfirmationReducer.reduce(
            removalConfirmationState,
            event: .confirmed
        )
        let integrationID = confirmation.integrationID
        // Removing and re-adding an integration can reuse its canonical ID.
        // Invalidate any late continuation from the removed adapter generation
        // before destructive backend work begins.
        bumpAuthenticationGeneration(for: integrationID)
        operationStates[integrationID, default: IntegrationOperationState()].isRemoving = true
        defer {
            operationStates[integrationID]?.isRemoving = false
            removalConfirmationState = IntegrationRemovalConfirmationReducer.reduce(
                removalConfirmationState,
                event: .finished
            )
        }

        do {
            try await backend.removeIntegration(id: integrationID)
            if let onIntegrationSignedOut {
                let kind = integrations.first { $0.id == integrationID }?.kind
                    ?? IntegrationKind.allCases.first { IntegrationAdapterFactory.canonicalInstanceID(for: $0) == integrationID }
                if let kind { await onIntegrationSignedOut(integrationID, kind) }
            }
        } catch {
            operationAlert = IntegrationOperationAlert(operation: .remove, integrationName: confirmation.integrationName)
        }
        if activeAuthentication?.integrationID == integrationID {
            activeAuthentication = nil
        }
        authenticationStates.removeValue(forKey: integrationID)
        await reload()
    }

    func dismissOperationAlert() {
        operationAlert = nil
    }

    /// Alert-ready binding for non-authentication operation failures. The
    /// values contain only operation-classified safe copy, never raw adapter
    /// errors, so a shell can present them directly.
    var operationAlertPresentationBinding: Binding<IntegrationOperationAlert?> {
        Binding(
            get: { self.operationAlert },
            set: { newValue in
                if newValue == nil {
                    self.dismissOperationAlert()
                }
            }
        )
    }

    // MARK: - Private helpers

    private func finishSuccessfulAuthentication(integrationID: IntegrationID, integrationName: String) async {
        do {
            try await backend.startIntegration(id: integrationID)
        } catch {
            operationAlert = IntegrationOperationAlert(operation: .startAfterSignIn, integrationName: integrationName)
        }
        await reload()
    }

    private func publishAuthentication(_ state: IntegrationAuthenticationFlowState) {
        activeAuthentication = state
        authenticationStates[state.integrationID] = state
    }

    private func bumpAuthenticationGeneration(for integrationID: IntegrationID) {
        authenticationGenerations[integrationID, default: 0] &+= 1
    }

    private func isCurrentAuthentication(integrationID: IntegrationID, generation: UInt64) -> Bool {
        activeAuthentication?.integrationID == integrationID && authenticationGenerations[integrationID] == generation
    }

    private func displayName(for integration: IntegrationInstance) -> String {
        let trimmed = integration.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? IntegrationCatalog.displayName(for: integration.kind) : trimmed
    }
}
