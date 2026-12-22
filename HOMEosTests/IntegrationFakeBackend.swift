import Foundation
import HomeCore
@testable import HOMEos

/// In-memory backend double for hosted integration-settings tests. It records
/// authentication input shapes and drives only scripted continuations; it never
/// contacts the network or uses real credentials.
actor FakeIntegrationSettingsBackend: IntegrationSettingsBackend {
    func addTapoManualHost(id: IntegrationID, host: String) async throws {
        throw HomeCoreError.unsupported("Fixture")
    }

    enum RecordedAuthenticationInput: Equatable, Sendable {
        case usernamePassword(username: String, password: String)
        case oneTimeCode(String)
        case refreshToken(String)
        case cancel
    }

    private var integrationStorage: [IntegrationInstance]
    private var healthStorage: [IntegrationID: AdapterHealth]
    private var beginContinuationQueue: [AuthenticationContinuation]
    private var continueContinuationQueue: [AuthenticationContinuation]
    private var beginFailure: HomeCoreError?
    private var continueFailure: HomeCoreError?
    private var refreshFailure: HomeCoreError?
    private var signOutFailure: HomeCoreError?
    private var removeFailure: HomeCoreError?
    private var configureFailure: HomeCoreError?
    private var startFailure: HomeCoreError?

    private(set) var beginInputs: [RecordedAuthenticationInput] = []
    private(set) var continueInputs: [RecordedAuthenticationInput] = []
    private(set) var cancelAuthenticationCalls: [IntegrationID] = []
    private(set) var refreshCalls: [IntegrationID] = []
    private(set) var signOutCalls: [IntegrationID] = []
    private(set) var removeCalls: [IntegrationID] = []
    private(set) var configureCalls: [IntegrationKind] = []
    private(set) var startCalls: [IntegrationID] = []

    init(
        integrations: [IntegrationInstance] = [],
        health: [IntegrationID: AdapterHealth] = [:],
        beginContinuations: [AuthenticationContinuation] = [],
        continueContinuations: [AuthenticationContinuation] = []
    ) {
        integrationStorage = integrations
        healthStorage = health
        beginContinuationQueue = beginContinuations
        continueContinuationQueue = continueContinuations
    }

    func setHealth(_ health: AdapterHealth, for integrationID: IntegrationID) {
        healthStorage[integrationID] = health
        if var integration = integrationStorage.first(where: { $0.id == integrationID }) {
            integration.health = health
            integrationStorage = integrationStorage.map { $0.id == integrationID ? integration : $0 }
        }
    }

    func setBeginContinuations(_ continuations: [AuthenticationContinuation]) {
        beginContinuationQueue = continuations
    }

    func setContinueContinuations(_ continuations: [AuthenticationContinuation]) {
        continueContinuationQueue = continuations
    }

    func setBeginFailure(_ error: HomeCoreError?) {
        beginFailure = error
    }

    func setContinueFailure(_ error: HomeCoreError?) {
        continueFailure = error
    }

    func setRefreshFailure(_ error: HomeCoreError?) {
        refreshFailure = error
    }

    func setSignOutFailure(_ error: HomeCoreError?) {
        signOutFailure = error
    }

    func setRemoveFailure(_ error: HomeCoreError?) {
        removeFailure = error
    }

    func setConfigureFailure(_ error: HomeCoreError?) {
        configureFailure = error
    }

    func setStartFailure(_ error: HomeCoreError?) {
        startFailure = error
    }

    func integrations() async -> [IntegrationInstance] {
        integrationStorage
    }

    func adapterHealth() async -> [IntegrationID: AdapterHealth] {
        healthStorage
    }

    func configureIntegration(_ kind: IntegrationKind) async throws -> IntegrationID {
        configureCalls.append(kind)
        if let configureFailure { throw configureFailure }
        let id = IntegrationAdapterFactory.canonicalInstanceID(for: kind)
        if integrationStorage.contains(where: { $0.id == id }) {
            return id
        }
        let instance = IntegrationAdapterFactory.makeInstance(kind: kind)
        integrationStorage.append(instance)
        healthStorage[id] = instance.health
        return id
    }

    func refreshIntegration(id integrationID: IntegrationID) async throws {
        refreshCalls.append(integrationID)
        if let refreshFailure { throw refreshFailure }
    }

    func signOutIntegration(id integrationID: IntegrationID) async throws {
        signOutCalls.append(integrationID)
        if let signOutFailure { throw signOutFailure }
        healthStorage[integrationID] = .notConfigured
        integrationStorage = integrationStorage.map { integration in
            guard integration.id == integrationID else { return integration }
            var copy = integration
            copy.health = .notConfigured
            return copy
        }
    }

    func removeIntegration(id integrationID: IntegrationID) async throws {
        removeCalls.append(integrationID)
        if let removeFailure { throw removeFailure }
        integrationStorage.removeAll { $0.id == integrationID }
        healthStorage.removeValue(forKey: integrationID)
    }

    func beginAuthentication(id integrationID: IntegrationID, input: AuthenticationInput) async throws -> AuthenticationContinuation {
        beginInputs.append(Self.record(input))
        if let beginFailure { throw beginFailure }
        guard !beginContinuationQueue.isEmpty else { return .authenticated }
        return beginContinuationQueue.removeFirst()
    }

    func continueAuthentication(id integrationID: IntegrationID, input: AuthenticationInput) async throws -> AuthenticationContinuation {
        continueInputs.append(Self.record(input))
        if let continueFailure { throw continueFailure }
        guard !continueContinuationQueue.isEmpty else { return .authenticated }
        return continueContinuationQueue.removeFirst()
    }

    func cancelAuthentication(id integrationID: IntegrationID) async {
        cancelAuthenticationCalls.append(integrationID)
    }

    func startIntegration(id integrationID: IntegrationID) async throws {
        startCalls.append(integrationID)
        if let startFailure { throw startFailure }
        healthStorage[integrationID] = AdapterHealth(state: .ready)
        integrationStorage = integrationStorage.map { integration in
            guard integration.id == integrationID else { return integration }
            var copy = integration
            copy.health = AdapterHealth(state: .ready)
            return copy
        }
    }

    private static func record(_ input: AuthenticationInput) -> RecordedAuthenticationInput {
        switch input {
        case .usernamePassword(let username, let password):
            return .usernamePassword(username: username, password: password)
        case .oneTimeCode(let code):
            return .oneTimeCode(code)
        case .refreshToken(let token):
            return .refreshToken(token)
        case .cancel:
            return .cancel
        }
    }
}
