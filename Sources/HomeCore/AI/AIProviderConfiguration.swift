import Foundation

/// Supported AI command-provider backends. The persisted raw value is stable
/// user settings data and must not be renamed casually.
public enum AIProviderKind: String, CaseIterable, Hashable, Codable, Sendable {
    case openAICompatible = "openai-compatible"
    case anthropic = "anthropic"
}

/// Non-secret AI provider settings stored in the ordinary settings table.
/// API keys are never represented here; they belong exclusively in
/// `CredentialStore` behind `AICredentialKeys`.
public struct AIProviderSettings: Hashable, Sendable {
    public var providerKind: AIProviderKind?
    public var openAIModel: String?
    public var openAIEndpoint: String?
    public var anthropicModel: String?

    public init(
        providerKind: AIProviderKind? = nil,
        openAIModel: String? = nil,
        openAIEndpoint: String? = nil,
        anthropicModel: String? = nil
    ) {
        self.providerKind = providerKind
        self.openAIModel = openAIModel
        self.openAIEndpoint = openAIEndpoint
        self.anthropicModel = anthropicModel
    }

    var normalized: AIProviderSettings {
        AIProviderSettings(
            providerKind: providerKind,
            openAIModel: Self.normalizedOptionalString(openAIModel),
            openAIEndpoint: Self.normalizedOptionalString(openAIEndpoint),
            anthropicModel: Self.normalizedOptionalString(anthropicModel)
        )
    }

    static func normalizedOptionalString(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

/// Credential-occupancy-aware AI configuration safe to expose to app UI. It
/// contains booleans for key presence only; secret key bytes are never copied
/// into this value.
public struct AIProviderConfiguration: Hashable, Sendable {
    public static let defaultOpenAIModel = "gpt-4.1-mini"
    public static let defaultAnthropicModel = "claude-3-5-haiku-latest"
    public static let defaultOpenAIEndpoint = URL(string: "https://api.openai.com/v1/chat/completions")!
    public static let defaultAnthropicEndpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    public var settings: AIProviderSettings
    public var hasOpenAIAPIKey: Bool
    public var hasAnthropicAPIKey: Bool

    public init(
        settings: AIProviderSettings,
        hasOpenAIAPIKey: Bool = false,
        hasAnthropicAPIKey: Bool = false
    ) {
        self.settings = settings
        self.hasOpenAIAPIKey = hasOpenAIAPIKey
        self.hasAnthropicAPIKey = hasAnthropicAPIKey
    }

    public var providerKind: AIProviderKind? { settings.providerKind }
    public var openAIModel: String { settings.openAIModel ?? Self.defaultOpenAIModel }
    public var anthropicModel: String { settings.anthropicModel ?? Self.defaultAnthropicModel }
    public var openAIEndpoint: String { settings.openAIEndpoint ?? Self.defaultOpenAIEndpoint.absoluteString }
}

enum AIProviderConfigurationError: Error, Equatable {
    case invalidEndpoint(String)
}

enum AIProviderConfigurationSupport {
    static func endpointURL(from storedValue: String?, default defaultURL: URL) throws -> URL {
        guard let storedValue else { return defaultURL }
        guard !storedValue.contains(where: { $0.isWhitespace }),
              let components = URLComponents(string: storedValue),
              let url = components.url,
              components.host?.isEmpty == false,
              components.user == nil,
              components.password == nil,
              components.fragment == nil else {
            throw AIProviderConfigurationError.invalidEndpoint("AI provider endpoint must be a valid HTTPS URL without embedded credentials or a fragment")
        }
        do {
            try AIProviderSupport.validateEndpoint(url)
        } catch {
            throw AIProviderConfigurationError.invalidEndpoint("AI provider endpoint must use HTTPS")
        }
        return url
    }

    static func makeProvider(
        kind: AIProviderKind,
        configuration: AIProviderConfiguration,
        openAIAPIKey: String?,
        anthropicAPIKey: String?
    ) throws -> any AICommandProvider {
        switch kind {
        case .openAICompatible:
            return OpenAICompatibleAIProvider(
                endpoint: try endpointURL(from: configuration.settings.openAIEndpoint, default: AIProviderConfiguration.defaultOpenAIEndpoint),
                model: configuration.openAIModel,
                apiKey: openAIAPIKey
            )
        case .anthropic:
            guard let anthropicAPIKey, !anthropicAPIKey.isEmpty else {
                throw HomeCoreError.notConfigured("An Anthropic API key is required before Ask HOMEos can use Anthropic")
            }
            return AnthropicAIProvider(
                endpoint: AIProviderConfiguration.defaultAnthropicEndpoint,
                model: configuration.anthropicModel,
                apiKey: anthropicAPIKey
            )
        }
    }

    static func string(fromSecretData data: Data?) -> String? {
        guard let data, let value = String(data: data, encoding: .utf8), !value.isEmpty else {
            return nil
        }
        return value
    }
}
