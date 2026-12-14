import Foundation
import Testing
@testable import HomeCore

actor SelectiveFailingCredentialStore: CredentialStore {
    let failingKey: CredentialKey

    init(failingKey: CredentialKey) {
        self.failingKey = failingKey
    }

    func secret(for key: CredentialKey) async throws -> Data? {
        if key == failingKey {
            throw CredentialStoreError.keychain(errSecItemNotFound)
        }
        return nil
    }

    func setSecret(_ data: Data?, for key: CredentialKey) async throws {
        if key == failingKey {
            throw CredentialStoreError.keychain(errSecItemNotFound)
        }
    }
}

struct AIProviderConfigurationTests {
    private func makeController() throws -> (HomeController, InMemoryCredentialStore) {
        let credentials = InMemoryCredentialStore()
        return (HomeController(persistence: try PersistenceController(), credentialStore: credentials), credentials)
    }

    @Test func settingsRoundTripNormalizesAndOnlyExposesSecretPresence() async throws {
        let (controller, credentials) = try makeController()

        try await controller.updateAIProviderSettings(AIProviderSettings(
            providerKind: .openAICompatible,
            openAIModel: "  gpt-test  ",
            openAIEndpoint: "  https://ai.example.test/v1/chat  ",
            anthropicModel: "   "
        ))
        try await controller.setAIProviderAPIKey(" open-key\n", for: .openAICompatible)

        let configuration = try await controller.aiProviderConfiguration()
        #expect(configuration.providerKind == .openAICompatible)
        #expect(configuration.settings.openAIModel == "gpt-test")
        #expect(configuration.settings.openAIEndpoint == "https://ai.example.test/v1/chat")
        #expect(configuration.settings.anthropicModel == nil)
        #expect(configuration.openAIModel == "gpt-test")
        #expect(configuration.anthropicModel == AIProviderConfiguration.defaultAnthropicModel)
        #expect(configuration.hasOpenAIAPIKey)
        #expect(!configuration.hasAnthropicAPIKey)

        let storedKey = try await credentials.secret(for: AICredentialKeys.openAIAPIKey)
        #expect(storedKey.flatMap { String(data: $0, encoding: .utf8) } == "open-key")
    }

    @Test func blankValuesClearNonSecretSettingsAndKeys() async throws {
        let (controller, _) = try makeController()
        try await controller.updateAIProviderSettings(AIProviderSettings(
            providerKind: .anthropic,
            openAIModel: "model",
            openAIEndpoint: "https://ai.example.test/v1/chat",
            anthropicModel: "claude-test"
        ))
        try await controller.setAIProviderAPIKey("secret", for: .anthropic)

        try await controller.updateAIProviderSettings(AIProviderSettings(
            providerKind: nil,
            openAIModel: " ",
            openAIEndpoint: "\n",
            anthropicModel: ""
        ))
        try await controller.setAIProviderAPIKey("  \n", for: .anthropic)

        let configuration = try await controller.aiProviderConfiguration()
        #expect(configuration.providerKind == nil)
        #expect(configuration.settings.openAIModel == nil)
        #expect(configuration.settings.openAIEndpoint == nil)
        #expect(configuration.settings.anthropicModel == nil)
        #expect(!configuration.hasAnthropicAPIKey)
    }

    @Test func insecureOrMalformedEndpointIsRejectedBeforePersistence() async throws {
        let (controller, _) = try makeController()
        let embeddedCredential = "embedded-secret"
        let endpoints = [
            "http://ai.example.test/v1/chat",
            "not a url",
            "https://",
            "https://ai.example.test/v1 chat",
            "https://user:\(embeddedCredential)@ai.example.test/v1/chat",
            "https://user@ai.example.test/v1/chat",
            "https://ai.example.test/v1/chat#fragment"
        ]
        for endpoint in endpoints {
            do {
                try await controller.updateAIProviderSettings(AIProviderSettings(
                    providerKind: .openAICompatible,
                    openAIEndpoint: endpoint
                ))
                Issue.record("Expected endpoint \(endpoint) to be rejected")
            } catch let error as HomeCoreError {
                guard case .commandRejected(let message) = error else {
                    Issue.record("Expected commandRejected, got \(error)")
                    continue
                }
                #expect(message.contains("HTTPS"))
                #expect(!message.contains(embeddedCredential))
            }
        }

        let configuration = try await controller.aiProviderConfiguration()
        #expect(configuration.settings.openAIEndpoint == nil)
    }

    @Test func validEndpointShapesRemainAcceptedAndConstructible() async throws {
        for endpoint in [
            "https://local-server:8443/v1/chat/completions",
            "https://ai.example.test/v1/chat?tenant=home",
            "https://ai.example.test/v1/%63hat"
        ] {
            let (controller, _) = try makeController()
            try await controller.updateAIProviderSettings(AIProviderSettings(
                providerKind: .openAICompatible,
                openAIEndpoint: endpoint
            ))

            let configuration = try await controller.aiProviderConfiguration()
            #expect(configuration.settings.openAIEndpoint == endpoint)
            _ = try await controller.makeConfiguredAIAssistantService()
        }
    }

    @Test func unselectedProviderProducesSafeConfigurationError() async throws {
        let (controller, _) = try makeController()
        do {
            _ = try await controller.makeConfiguredAIAssistantService()
            Issue.record("Expected unconfigured provider construction to fail")
        } catch let error as HomeCoreError {
            guard case .notConfigured(let message) = error else {
                Issue.record("Expected notConfigured, got \(error)")
                return
            }
            #expect(message.contains("Choose an AI provider"))
        }
    }

    @Test func openAIProviderFactoryUsesStoredCustomConfigurationAndOptionalKey() async throws {
        let configuration = AIProviderConfiguration(
            settings: AIProviderSettings(
                providerKind: .openAICompatible,
                openAIModel: "gpt-local",
                openAIEndpoint: "https://ai.example.test/v1/chat"
            ),
            hasOpenAIAPIKey: true
        )
        let provider = try AIProviderConfigurationSupport.makeProvider(
            kind: .openAICompatible,
            configuration: configuration,
            openAIAPIKey: "secret",
            anthropicAPIKey: nil
        )
        let openAI = try #require(provider as? OpenAICompatibleAIProvider)
        #expect(openAI.endpoint.absoluteString == "https://ai.example.test/v1/chat")
        #expect(openAI.model == "gpt-local")

        let (controller, _) = try makeController()
        try await controller.updateAIProviderSettings(configuration.settings)
        try await controller.setAIProviderAPIKey("secret", for: .openAICompatible)
        _ = try await controller.makeConfiguredAIAssistantService()
    }

    @Test func openAIProviderFactoryAppliesDefaultsWhenSettingsAreBlank() async throws {
        let configuration = AIProviderConfiguration(settings: AIProviderSettings(providerKind: .openAICompatible))
        let provider = try AIProviderConfigurationSupport.makeProvider(
            kind: .openAICompatible,
            configuration: configuration,
            openAIAPIKey: nil,
            anthropicAPIKey: nil
        )
        let openAI = try #require(provider as? OpenAICompatibleAIProvider)
        #expect(openAI.endpoint == AIProviderConfiguration.defaultOpenAIEndpoint)
        #expect(openAI.model == AIProviderConfiguration.defaultOpenAIModel)
    }

    @Test func anthropicRequiresAKeyAndUsesSecureDefaults() async throws {
        let configuration = AIProviderConfiguration(settings: AIProviderSettings(providerKind: .anthropic))
        do {
            _ = try AIProviderConfigurationSupport.makeProvider(
                kind: .anthropic,
                configuration: configuration,
                openAIAPIKey: nil,
                anthropicAPIKey: nil
            )
            Issue.record("Expected Anthropic construction without a key to fail")
        } catch let error as HomeCoreError {
            guard case .notConfigured(let message) = error else {
                Issue.record("Expected notConfigured, got \(error)")
                return
            }
            #expect(message.contains("Anthropic API key"))
        }

        let provider = try AIProviderConfigurationSupport.makeProvider(
            kind: .anthropic,
            configuration: configuration,
            openAIAPIKey: nil,
            anthropicAPIKey: "secret"
        )
        let anthropic = try #require(provider as? AnthropicAIProvider)
        #expect(anthropic.endpoint == AIProviderConfiguration.defaultAnthropicEndpoint)
        #expect(anthropic.model == AIProviderConfiguration.defaultAnthropicModel)
    }

    @Test func storedLegacyInvalidEndpointFailsClosedBeforeAnyNetworkUse() async throws {
        let embeddedCredential = "legacy-embedded-secret"
        for endpoint in [
            "http://insecure.example.test",
            "https://user:\(embeddedCredential)@ai.example.test/v1/chat",
            "https://ai.example.test/v1/chat#fragment"
        ] {
            let persistence = try PersistenceController()
            try await persistence.setSetting(AIProviderKind.openAICompatible.rawValue, forKey: AISettingsKeys.provider)
            try await persistence.setSetting(endpoint, forKey: AISettingsKeys.openAIEndpoint)
            let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())

            do {
                _ = try await controller.makeConfiguredAIAssistantService()
                Issue.record("Expected insecure stored endpoint to fail closed")
            } catch let error as HomeCoreError {
                guard case .notConfigured(let message) = error else {
                    Issue.record("Expected notConfigured, got \(error)")
                    continue
                }
                #expect(message.contains("HTTPS"))
                #expect(!message.contains(embeddedCredential))
            }
        }
    }

    @Test func garbagePersistedProviderKindFallsBackToUnconfigured() async throws {
        let persistence = try PersistenceController()
        try await persistence.setSetting("future-provider", forKey: AISettingsKeys.provider)
        let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())

        let configuration = try await controller.aiProviderConfiguration()
        #expect(configuration.providerKind == nil)
        do {
            _ = try await controller.makeConfiguredAIAssistantService()
            Issue.record("Expected unknown persisted provider to remain unconfigured")
        } catch let error as HomeCoreError {
            guard case .notConfigured(let message) = error else {
                Issue.record("Expected notConfigured, got \(error)")
                return
            }
            #expect(message.contains("Choose an AI provider"))
        }
    }

    @Test func corruptOrEmptyCredentialDataCountsAsAbsentInSafeSnapshot() async throws {
        let persistence = try PersistenceController()
        let credentials = InMemoryCredentialStore()
        try await credentials.setSecret(Data(), for: AICredentialKeys.openAIAPIKey)
        try await credentials.setSecret(Data([0xFF, 0xFE, 0xFD]), for: AICredentialKeys.anthropicAPIKey)
        let controller = HomeController(persistence: persistence, credentialStore: credentials)

        let configuration = try await controller.aiProviderConfiguration()
        #expect(!configuration.hasOpenAIAPIKey)
        #expect(!configuration.hasAnthropicAPIKey)
    }

    @Test func nonSecretSettingsUpdatePreservesStoredProviderKeys() async throws {
        let (controller, credentials) = try makeController()
        try await controller.setAIProviderAPIKey("first-key", for: .openAICompatible)
        try await controller.updateAIProviderSettings(AIProviderSettings(
            providerKind: .openAICompatible,
            openAIModel: "changed-model"
        ))

        let storedKey = try await credentials.secret(for: AICredentialKeys.openAIAPIKey)
        #expect(storedKey.flatMap { String(data: $0, encoding: .utf8) } == "first-key")
    }

    @Test func constructionReadsOnlyTheSelectedProviderCredential() async throws {
        let persistence = try PersistenceController()
        try await persistence.setSetting(AIProviderKind.openAICompatible.rawValue, forKey: AISettingsKeys.provider)
        let credentials = SelectiveFailingCredentialStore(failingKey: AICredentialKeys.anthropicAPIKey)
        let controller = HomeController(persistence: persistence, credentialStore: credentials)

        // The Anthropic item is deliberately unavailable. OpenAI-compatible
        // construction must not read it merely to discard it.
        _ = try await controller.makeConfiguredAIAssistantService()
    }
}
