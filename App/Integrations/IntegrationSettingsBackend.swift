import Foundation
import HomeCore

/// Narrow backend contract used by the integrations/settings coordinator.
///
/// This protocol is intentionally independent of `HomeController` and concrete
/// adapters. Tests inject fake continuations, while a later shell PR can retain
/// the same coordinator and swap only this implementation. Direct adapter use
/// is confined to the backend implementation and only for the interactive
/// authentication path explicitly allowed by the frontend contract.
protocol IntegrationSettingsBackend: Sendable {
    func integrations() async -> [IntegrationInstance]
    func adapterHealth() async -> [IntegrationID: AdapterHealth]

    /// Configures the canonical instance for a kind and returns its ID. This
    /// does not authenticate or start the integration.
    func configureIntegration(_ kind: IntegrationKind) async throws -> IntegrationID

    func refreshIntegration(id: IntegrationID) async throws
    func signOutIntegration(id: IntegrationID) async throws
    func removeIntegration(id: IntegrationID) async throws

    func beginAuthentication(id: IntegrationID, input: AuthenticationInput) async throws -> AuthenticationContinuation
    func continueAuthentication(id: IntegrationID, input: AuthenticationInput) async throws -> AuthenticationContinuation
    func cancelAuthentication(id: IntegrationID) async

    /// Starts the adapter after a successful interactive authentication, as
    /// required by the frontend contract. This is not part of the reducer state
    /// because authentication success and adapter startup are distinct truths.
    func startIntegration(id: IntegrationID) async throws
}

/// Production backend bridge. It is provided for the later shell wiring PR;
/// nothing in this branch installs it into the app shell.
struct HomeControllerIntegrationSettingsBackend: IntegrationSettingsBackend {
    let controller: HomeController

    func integrations() async -> [IntegrationInstance] {
        await controller.integrations()
    }

    func adapterHealth() async -> [IntegrationID: AdapterHealth] {
        await controller.adapterHealth()
    }

    func configureIntegration(_ kind: IntegrationKind) async throws -> IntegrationID {
        let adapter = try await controller.configureIntegration(kind)
        return adapter.integrationID
    }

    func refreshIntegration(id: IntegrationID) async throws {
        try await controller.refreshIntegration(id: id)
    }

    func signOutIntegration(id: IntegrationID) async throws {
        try await controller.signOutIntegration(id: id)
    }

    func removeIntegration(id: IntegrationID) async throws {
        try await controller.removeIntegration(id: id, signOutFirst: true)
    }

    func beginAuthentication(id: IntegrationID, input: AuthenticationInput) async throws -> AuthenticationContinuation {
        let authenticating = try await authenticatingAdapter(id: id)
        return try await authenticating.beginAuthentication(input)
    }

    func continueAuthentication(id: IntegrationID, input: AuthenticationInput) async throws -> AuthenticationContinuation {
        let authenticating = try await authenticatingAdapter(id: id)
        return try await authenticating.continueAuthentication(input)
    }

    func cancelAuthentication(id: IntegrationID) async {
        guard let adapter = await controller.adapter(id: id),
              let authenticating = adapter as? any InteractiveAuthenticatingAdapter else {
            return
        }
        await authenticating.cancelAuthentication()
    }

    func startIntegration(id: IntegrationID) async throws {
        guard let adapter = await controller.adapter(id: id) else {
            throw HomeCoreError.notConfigured("No adapter registered for \(id.rawValue)")
        }
        try await adapter.start()
    }

    private func authenticatingAdapter(id: IntegrationID) async throws -> any InteractiveAuthenticatingAdapter {
        guard let adapter = await controller.adapter(id: id) else {
            throw HomeCoreError.notConfigured("No adapter registered for \(id.rawValue)")
        }
        guard let authenticating = adapter as? any InteractiveAuthenticatingAdapter else {
            throw HomeCoreError.unsupported("Integration \(id.rawValue) does not support interactive authentication")
        }
        return authenticating
    }
}
