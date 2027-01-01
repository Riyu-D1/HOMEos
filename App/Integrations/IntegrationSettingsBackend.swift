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
    func addTapoManualHost(id: IntegrationID, host: String) async throws
    /// Forgets one saved Tapo address; nil-safe default throws so fakes that do
    /// not model host lists stay source-compatible.
    func removeTapoHost(id: IntegrationID, host: String) async throws
    func signOutIntegration(id: IntegrationID) async throws
    func removeIntegration(id: IntegrationID) async throws

    func beginAuthentication(id: IntegrationID, input: AuthenticationInput) async throws -> AuthenticationContinuation
    func continueAuthentication(id: IntegrationID, input: AuthenticationInput) async throws -> AuthenticationContinuation
    func cancelAuthentication(id: IntegrationID) async

    /// Starts the adapter after a successful interactive authentication, as
    /// required by the frontend contract. This is not part of the reducer state
    /// because authentication success and adapter startup are distinct truths.
    func startIntegration(id: IntegrationID) async throws

    /// Hive-only account surface (Holiday mode). Optional: backends/fakes that
    /// do not model Hive throw here and the detail view simply omits it.
    func hiveHolidayBackend(id: IntegrationID) async throws -> any HiveHolidayModeBackend
}

extension IntegrationSettingsBackend {
    func hiveHolidayBackend(id: IntegrationID) async throws -> any HiveHolidayModeBackend {
        throw HomeCoreError.unsupported("Hive Holiday mode is unavailable here")
    }

    func removeTapoHost(id: IntegrationID, host: String) async throws {
        throw HomeCoreError.unsupported("Saved Tapo addresses are unavailable here")
    }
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

    func hiveHolidayBackend(id: IntegrationID) async throws -> any HiveHolidayModeBackend {
        guard let integration = await controller.integration(id: id), integration.kind == .hive else {
            throw HomeCoreError.unsupported("Holiday mode belongs to the Hive integration")
        }
        return HomeControllerHiveHolidayModeBackend(controller: controller, integrationID: id)
    }

    func addTapoManualHost(id: IntegrationID, host: String) async throws {
        try await controller.addTapoManualHost(id: id, host: host)
    }

    func removeTapoHost(id: IntegrationID, host: String) async throws {
        try await controller.removeTapoHost(id: id, host: host)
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

#if DEBUG
/// UI-test-only backend (launch argument `--ui-test-scripted-auth`): forwards
/// everything to the real backend except the sign-in calls, which return
/// scripted outcomes after a short delay so the in-progress state is visible.
/// It never contacts a vendor. Password `needs-2fa` asks for a code,
/// `offline` fails as a network error, anything else is rejected, and every
/// code is rejected.
struct UITestScriptedAuthenticationBackend: IntegrationSettingsBackend {
    let base: any IntegrationSettingsBackend

    func integrations() async -> [IntegrationInstance] { await base.integrations() }
    func adapterHealth() async -> [IntegrationID: AdapterHealth] { await base.adapterHealth() }
    func configureIntegration(_ kind: IntegrationKind) async throws -> IntegrationID { try await base.configureIntegration(kind) }
    func refreshIntegration(id: IntegrationID) async throws { try await base.refreshIntegration(id: id) }
    func addTapoManualHost(id: IntegrationID, host: String) async throws {
        throw HomeCoreError.unsupported("Unavailable in scripted sign-in")
    }
    func signOutIntegration(id: IntegrationID) async throws { try await base.signOutIntegration(id: id) }
    func removeIntegration(id: IntegrationID) async throws { try await base.removeIntegration(id: id) }
    func cancelAuthentication(id: IntegrationID) async {}
    func startIntegration(id: IntegrationID) async throws {}

    func beginAuthentication(id: IntegrationID, input: AuthenticationInput) async throws -> AuthenticationContinuation {
        try await Task.sleep(nanoseconds: 3_000_000_000)
        // Rejection is the default so a character dropped by XCUI typing can
        // never turn the error-path test into a different outcome.
        if case .usernamePassword(_, let password) = input {
            if password == "needs-2fa" { return .needsOneTimeCode(prompt: "Enter the code sent to your phone.") }
            if password == "offline" { throw URLError(.notConnectedToInternet) }
        }
        throw HomeCoreError.authenticationFailed("401 unauthorized")
    }

    func continueAuthentication(id: IntegrationID, input: AuthenticationInput) async throws -> AuthenticationContinuation {
        try await Task.sleep(nanoseconds: 500_000_000)
        throw HomeCoreError.authenticationFailed("incorrect code")
    }
}
#endif
