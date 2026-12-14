import Foundation
import HomeCore

/// Editable, non-secret AI provider form state. Raw text is retained while the
/// user types; normalization to nil happens only when an explicit save plan is
/// constructed. API keys are deliberately absent from this value.
struct AIProviderSettingsDraft: Equatable, Sendable {
    var providerKind: AIProviderKind?
    var openAIModel: String
    var openAIEndpoint: String
    var anthropicModel: String

    init(
        providerKind: AIProviderKind? = nil,
        openAIModel: String = "",
        openAIEndpoint: String = "",
        anthropicModel: String = ""
    ) {
        self.providerKind = providerKind
        self.openAIModel = openAIModel
        self.openAIEndpoint = openAIEndpoint
        self.anthropicModel = anthropicModel
    }

    init(configuration: AIProviderConfiguration) {
        self.init(
            providerKind: configuration.settings.providerKind,
            openAIModel: configuration.settings.openAIModel ?? "",
            openAIEndpoint: configuration.settings.openAIEndpoint ?? "",
            anthropicModel: configuration.settings.anthropicModel ?? ""
        )
    }

    /// Blank model and endpoint values mean "use the provider default". This
    /// mirrors the backend normalization locally so tests can inspect the exact
    /// non-secret settings the coordinator intends to write.
    var normalizedSettings: AIProviderSettings {
        AIProviderSettings(
            providerKind: providerKind,
            openAIModel: Self.normalizedOptionalString(openAIModel),
            openAIEndpoint: Self.normalizedOptionalString(openAIEndpoint),
            anthropicModel: Self.normalizedOptionalString(anthropicModel)
        )
    }

    static func normalizedOptionalString(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum AIProviderSettingsLoadState: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed
}

enum AIProviderSettingsFeedbackKind: Equatable, Sendable {
    case success
    case failure
}

/// User-facing operation feedback. The message is always curated copy created
/// by this feature; raw backend errors are never stored in state.
struct AIProviderSettingsFeedback: Equatable, Sendable {
    var kind: AIProviderSettingsFeedbackKind
    var message: String
}

/// Confirmation input for the deliberately immediate destructive key-removal
/// action. Provider/model/endpoint drafts are not changed by that action.
struct AIProviderKeyRemovalConfirmation: Equatable, Sendable {
    var providerKind: AIProviderKind

    var providerName: String {
        AIProviderSettingsCopy.displayName(for: providerKind)
    }

    var title: String {
        "Remove saved \(providerName) key?"
    }

    var message: String {
        "This removes the saved key immediately. Provider, model and endpoint settings, including unsaved edits, are not changed. This cannot be undone."
    }

    var confirmTitle: String {
        "Remove key"
    }
}

/// Non-secret, occupancy-only state for the settings surface. `configuration`
/// contains saved-key booleans, never key bytes; transient key input lives only
/// in the coordinator-owned `AIProviderKeySecretStore`.
struct AIProviderSettingsState: Equatable, Sendable {
    var loadState: AIProviderSettingsLoadState = .idle
    var configuration: AIProviderConfiguration?
    var draft = AIProviderSettingsDraft()
    var isSaving = false
    var removingKeyProvider: AIProviderKind?
    var removalConfirmation: AIProviderKeyRemovalConfirmation?
    var feedback: AIProviderSettingsFeedback?

    var isRemovingKey: Bool {
        removingKeyProvider != nil
    }

    var isDirty: Bool {
        guard let configuration else { return false }
        return draft != AIProviderSettingsDraft(configuration: configuration)
    }

    func hasSavedKey(for providerKind: AIProviderKind) -> Bool {
        guard let configuration else { return false }
        switch providerKind {
        case .openAICompatible:
            return configuration.hasOpenAIAPIKey
        case .anthropic:
            return configuration.hasAnthropicAPIKey
        }
    }
}

enum AIProviderSettingsValidationIssue: Equatable, Sendable {
    case invalidOpenAIEndpoint
    case anthropicKeyRequired

    var message: String {
        switch self {
        case .invalidOpenAIEndpoint:
            return AIProviderSettingsCopy.invalidOpenAIEndpointMessage
        case .anthropicKeyRequired:
            return AIProviderSettingsCopy.anthropicKeyRequiredMessage
        }
    }
}

/// Save input with no secret bytes. When `replacementKeyProvider` is non-nil,
/// the coordinator separately possesses a transient secure-field value to write
/// for that provider. Empty/whitespace key input is intentionally represented
/// as nil and therefore means "keep the existing key".
struct AIProviderSavePlan: Equatable, Sendable {
    var settings: AIProviderSettings
    var replacementKeyProvider: AIProviderKind?
}

enum AIProviderSettingsSaveFailureKind: Equatable, Sendable {
    case endpointRejected
    case settingsWriteFailed
    case keyWriteFailed
    case refreshFailed
}

enum AIProviderKeyRemovalFailureKind: Equatable, Sendable {
    case removalWriteFailed
    case refreshFailed
}

enum AIProviderSettingsEvent: Equatable, Sendable {
    case loadStarted
    case loadSucceeded(AIProviderConfiguration)
    case loadFailed
    case providerSelected(AIProviderKind?)
    case openAIModelChanged(String)
    case openAIEndpointChanged(String)
    case anthropicModelChanged(String)
    case discardChanges
    case saveStarted
    case saveSucceeded(AIProviderConfiguration)
    case saveFailed(kind: AIProviderSettingsSaveFailureKind, configuration: AIProviderConfiguration?)
    case removeKeyRequested(AIProviderKind)
    case removeKeyCancelled
    case removeKeyStarted
    case removeKeySucceeded(AIProviderConfiguration)
    case removeKeyFailed(kind: AIProviderKeyRemovalFailureKind, configuration: AIProviderConfiguration?)
    case dismissed
}

/// Pure validation and state-transition logic for AI provider settings. It has
/// no backend, Keychain, network, task or secret-value dependency and can be
/// hosted-tested without rendering SwiftUI.
enum AIProviderSettingsReducer {
    static func reduce(
        _ state: AIProviderSettingsState,
        event: AIProviderSettingsEvent
    ) -> AIProviderSettingsState {
        var next = state
        switch event {
        case .loadStarted:
            guard !next.isSaving, !next.isRemovingKey else { return next }
            next.loadState = .loading
            next.feedback = nil

        case .loadSucceeded(let configuration):
            next.loadState = .loaded
            next.configuration = configuration
            next.draft = AIProviderSettingsDraft(configuration: configuration)
            next.isSaving = false
            next.removingKeyProvider = nil
            next.removalConfirmation = nil
            next.feedback = nil

        case .loadFailed:
            next.loadState = .failed
            next.isSaving = false
            next.removingKeyProvider = nil
            next.removalConfirmation = nil
            next.feedback = nil

        case .providerSelected(let providerKind):
            guard canEdit(next) else { return next }
            next.draft.providerKind = providerKind
            next.feedback = nil

        case .openAIModelChanged(let value):
            guard canEdit(next) else { return next }
            next.draft.openAIModel = value
            next.feedback = nil

        case .openAIEndpointChanged(let value):
            guard canEdit(next) else { return next }
            next.draft.openAIEndpoint = value
            next.feedback = nil

        case .anthropicModelChanged(let value):
            guard canEdit(next) else { return next }
            next.draft.anthropicModel = value
            next.feedback = nil

        case .discardChanges:
            guard canEdit(next), let configuration = next.configuration else { return next }
            next.draft = AIProviderSettingsDraft(configuration: configuration)
            next.feedback = nil

        case .saveStarted:
            guard next.loadState == .loaded, !next.isSaving, !next.isRemovingKey else { return next }
            next.isSaving = true
            next.feedback = nil

        case .saveSucceeded(let configuration):
            guard next.isSaving else { return next }
            next.isSaving = false
            next.configuration = configuration
            next.draft = AIProviderSettingsDraft(configuration: configuration)
            next.feedback = AIProviderSettingsFeedback(
                kind: .success,
                message: AIProviderSettingsCopy.saveSucceededMessage
            )

        case .saveFailed(let kind, let refreshedConfiguration):
            guard next.isSaving else { return next }
            next.isSaving = false
            if let refreshedConfiguration {
                next.configuration = refreshedConfiguration
                // When a refreshed configuration is supplied, the non-secret
                // settings write is known to have succeeded. Resetting the
                // draft to that truth cannot discard unsaved non-secret work.
                next.draft = AIProviderSettingsDraft(configuration: refreshedConfiguration)
            }
            next.feedback = AIProviderSettingsFeedback(
                kind: .failure,
                message: AIProviderSettingsCopy.saveFailureMessage(for: kind)
            )

        case .removeKeyRequested(let providerKind):
            guard canEdit(next), next.hasSavedKey(for: providerKind) else { return next }
            next.removalConfirmation = AIProviderKeyRemovalConfirmation(providerKind: providerKind)
            next.feedback = nil

        case .removeKeyCancelled:
            next.removalConfirmation = nil

        case .removeKeyStarted:
            guard let confirmation = next.removalConfirmation, !next.isSaving, !next.isRemovingKey else { return next }
            next.removalConfirmation = nil
            next.removingKeyProvider = confirmation.providerKind
            next.feedback = nil

        case .removeKeySucceeded(let configuration):
            guard let removingKeyProvider = next.removingKeyProvider else { return next }
            next.removingKeyProvider = nil
            next.configuration = configuration
            // Key removal is independent of the unsaved non-secret draft, so
            // the draft deliberately remains untouched here.
            next.feedback = AIProviderSettingsFeedback(
                kind: .success,
                message: AIProviderSettingsCopy.keyRemovalSucceededMessage(for: removingKeyProvider)
            )

        case .removeKeyFailed(let kind, let refreshedConfiguration):
            guard let removingKeyProvider = next.removingKeyProvider else { return next }
            next.removingKeyProvider = nil
            if let refreshedConfiguration {
                next.configuration = refreshedConfiguration
            }
            next.feedback = AIProviderSettingsFeedback(
                kind: .failure,
                message: AIProviderSettingsCopy.keyRemovalFailureMessage(for: kind, providerKind: removingKeyProvider)
            )

        case .dismissed:
            // Dismissal never cancels an in-flight backend write implicitly,
            // but it must not leave a stale destructive confirmation behind.
            next.removalConfirmation = nil
        }
        return next
    }

    /// Local, user-input-oriented endpoint validation. It deliberately checks
    /// only obvious shape mistakes: complete HTTPS URL, host, no whitespace,
    /// no userinfo and no fragment. The backend remains authoritative when the
    /// settings are written.
    static func isValidOpenAIEndpoint(_ input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        if trimmed.contains(where: { $0.isWhitespace }) { return false }
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.fragment == nil else {
            return false
        }
        return true
    }

    static func validationIssues(
        draft: AIProviderSettingsDraft,
        configuration: AIProviderConfiguration?,
        enteredKeyIsPresent: Bool
    ) -> [AIProviderSettingsValidationIssue] {
        var issues: [AIProviderSettingsValidationIssue] = []
        if !isValidOpenAIEndpoint(draft.openAIEndpoint) {
            issues.append(.invalidOpenAIEndpoint)
        }
        if draft.providerKind == .anthropic,
           configuration?.hasAnthropicAPIKey != true,
           !enteredKeyIsPresent {
            issues.append(.anthropicKeyRequired)
        }
        return issues
    }

    static func savePlan(
        draft: AIProviderSettingsDraft,
        enteredKeyIsPresent: Bool
    ) -> AIProviderSavePlan {
        AIProviderSavePlan(
            settings: draft.normalizedSettings,
            replacementKeyProvider: enteredKeyIsPresent ? draft.providerKind : nil
        )
    }

    private static func canEdit(_ state: AIProviderSettingsState) -> Bool {
        state.loadState == .loaded && !state.isSaving && !state.isRemovingKey
    }
}

/// Curated copy and naming helpers for the AI provider settings feature. These
/// strings never interpolate raw backend errors or secret material.
enum AIProviderSettingsCopy {
    static let invalidOpenAIEndpointMessage = "Use a complete HTTPS endpoint without embedded credentials or a fragment, for example \(AIProviderConfiguration.defaultOpenAIEndpoint.absoluteString)."
    static let anthropicKeyRequiredMessage = "Anthropic needs an API key before it can be selected. Enter a key to save with these settings."
    static let saveSucceededMessage = "AI provider settings saved. HOMEos did not contact the AI provider."
    static let loadFailedMessage = "AI provider settings couldn't be loaded. Try again."

    static func displayName(for providerKind: AIProviderKind) -> String {
        switch providerKind {
        case .openAICompatible:
            return "OpenAI-compatible"
        case .anthropic:
            return "Anthropic"
        }
    }

    static func displayName(for providerKind: AIProviderKind?) -> String {
        guard let providerKind else { return "No AI provider" }
        return displayName(for: providerKind)
    }

    static func saveFailureMessage(for kind: AIProviderSettingsSaveFailureKind) -> String {
        switch kind {
        case .endpointRejected:
            return "The endpoint couldn't be saved. Use a complete HTTPS endpoint. No API key changes were made."
        case .settingsWriteFailed:
            return "AI provider settings couldn't be saved. No API key changes were made. Try again."
        case .keyWriteFailed:
            return "Provider, model and endpoint settings were saved, but the replacement key couldn't be stored. HOMEos did not undo those settings. Check the key status and try again."
        case .refreshFailed:
            return "AI provider settings were saved, but HOMEos couldn't re-read the saved status. Visible values reflect the completed write."
        }
    }

    static func keyRemovalSucceededMessage(for providerKind: AIProviderKind) -> String {
        "\(displayName(for: providerKind)) key removed. Provider, model and endpoint settings were not changed."
    }

    static func keyRemovalFailureMessage(
        for kind: AIProviderKeyRemovalFailureKind,
        providerKind: AIProviderKind
    ) -> String {
        let providerName = displayName(for: providerKind)
        switch kind {
        case .removalWriteFailed:
            return "HOMEos couldn't confirm removal of the saved \(providerName) key. Provider, model and endpoint settings were not changed. Check the key status and try again."
        case .refreshFailed:
            return "The \(providerName) key was removed, but HOMEos couldn't re-read the saved status. Visible key status reflects the completed removal. Provider, model and endpoint settings were not changed."
        }
    }
}

extension AIProviderKind {
    /// Short stable suffix for accessibility identifiers. These are UI-test
    /// contracts, not persisted values, so they are simpler than the backend
    /// raw values.
    var aiSettingsAccessibilitySuffix: String {
        switch self {
        case .openAICompatible:
            return "openai"
        case .anthropic:
            return "anthropic"
        }
    }
}
