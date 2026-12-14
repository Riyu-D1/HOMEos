import Foundation
import HomeCore

/// Narrow backend contract for AI provider settings.
///
/// The UI and coordinator deliberately cannot reach `CredentialStore`,
/// persistence, HTTP clients or concrete AI provider objects through this
/// surface. Configuration snapshots expose key occupancy only. Replacement key
/// bytes cross this boundary only at the explicit moment of a save/remove
/// operation and are otherwise confined to the coordinator's transient secure
/// input store.
protocol AIProviderSettingsBackend: Sendable {
    func aiProviderConfiguration() async throws -> AIProviderConfiguration
    func updateAIProviderSettings(_ settings: AIProviderSettings) async throws
    func setAIProviderAPIKey(_ apiKey: String?, for providerKind: AIProviderKind) async throws
}

/// Production bridge used by the shell settings destination. Shell startup
/// and navigation own when this destination is visible; writes remain explicit.
struct HomeControllerAIProviderSettingsBackend: AIProviderSettingsBackend {
    let controller: HomeController

    func aiProviderConfiguration() async throws -> AIProviderConfiguration {
        try await controller.aiProviderConfiguration()
    }

    func updateAIProviderSettings(_ settings: AIProviderSettings) async throws {
        try await controller.updateAIProviderSettings(settings)
    }

    func setAIProviderAPIKey(_ apiKey: String?, for providerKind: AIProviderKind) async throws {
        try await controller.setAIProviderAPIKey(apiKey, for: providerKind)
    }
}
