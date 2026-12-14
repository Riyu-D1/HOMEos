import Foundation
import Testing
import HomeCore
@testable import HOMEos

/// Pure validation/reducer coverage for the AI provider settings feature. No
/// SwiftUI rendering, backend, network, persistence or real credentials are
/// involved.
struct AIProviderSettingsReducerTests {

    private func configuration(
        providerKind: AIProviderKind? = nil,
        openAIModel: String? = nil,
        openAIEndpoint: String? = nil,
        anthropicModel: String? = nil,
        hasOpenAIKey: Bool = false,
        hasAnthropicKey: Bool = false
    ) -> AIProviderConfiguration {
        AIProviderConfiguration(
            settings: AIProviderSettings(
                providerKind: providerKind,
                openAIModel: openAIModel,
                openAIEndpoint: openAIEndpoint,
                anthropicModel: anthropicModel
            ),
            hasOpenAIAPIKey: hasOpenAIKey,
            hasAnthropicAPIKey: hasAnthropicKey
        )
    }

    @Test func endpointValidationAcceptsBlankAndCompleteHTTPSURLs() {
        #expect(AIProviderSettingsReducer.isValidOpenAIEndpoint(""))
        #expect(AIProviderSettingsReducer.isValidOpenAIEndpoint("  \n"))
        #expect(AIProviderSettingsReducer.isValidOpenAIEndpoint("https://api.openai.com/v1/chat/completions"))
        #expect(AIProviderSettingsReducer.isValidOpenAIEndpoint("https://local-server:8443/v1/chat/completions"))
    }

    @Test func endpointValidationRejectsObviousShapeMistakes() {
        let invalidEndpoints = [
            "http://api.example.test/v1/chat",
            "not a url",
            "https://",
            "https://api.example.test/v1/chat with spaces",
            "https://user:password@api.example.test/v1/chat",
            "https://api.example.test/v1/chat#fragment"
        ]
        for endpoint in invalidEndpoints {
            #expect(!AIProviderSettingsReducer.isValidOpenAIEndpoint(endpoint), "Expected \(endpoint) to be rejected")
        }
    }

    @Test func blankDraftFieldsNormalizeToProviderDefaultsAndOtherProviderFieldsAreRetained() {
        let draft = AIProviderSettingsDraft(
            providerKind: .openAICompatible,
            openAIModel: "  \n",
            openAIEndpoint: "",
            anthropicModel: "claude-custom"
        )

        let settings = draft.normalizedSettings
        #expect(settings.providerKind == .openAICompatible)
        #expect(settings.openAIModel == nil)
        #expect(settings.openAIEndpoint == nil)
        #expect(settings.anthropicModel == "claude-custom")
    }

    @Test func whitespaceOnlyDraftValuesNormalizeToNil() {
        let draft = AIProviderSettingsDraft(
            providerKind: .anthropic,
            openAIModel: " ",
            openAIEndpoint: "\n\t",
            anthropicModel: "   "
        )

        #expect(draft.normalizedSettings.openAIModel == nil)
        #expect(draft.normalizedSettings.openAIEndpoint == nil)
        #expect(draft.normalizedSettings.anthropicModel == nil)
    }

    @Test func anthropicValidationRequiresSavedOrNewlyEnteredKey() {
        var draft = AIProviderSettingsDraft(providerKind: .anthropic)
        let withoutKey = configuration(providerKind: .anthropic, hasAnthropicKey: false)
        #expect(
            AIProviderSettingsReducer.validationIssues(
                draft: draft,
                configuration: withoutKey,
                enteredKeyIsPresent: false
            ) == [.anthropicKeyRequired]
        )
        #expect(
            AIProviderSettingsReducer.validationIssues(
                draft: draft,
                configuration: withoutKey,
                enteredKeyIsPresent: true
            ).isEmpty
        )

        let withSavedKey = configuration(providerKind: .anthropic, hasAnthropicKey: true)
        #expect(
            AIProviderSettingsReducer.validationIssues(
                draft: draft,
                configuration: withSavedKey,
                enteredKeyIsPresent: false
            ).isEmpty
        )

        draft.providerKind = .openAICompatible
        #expect(
            AIProviderSettingsReducer.validationIssues(
                draft: draft,
                configuration: withoutKey,
                enteredKeyIsPresent: false
            ).isEmpty
        )
    }

    @Test func invalidEndpointIsAValidationIssueEvenWhenOpenAIIsNotSelected() {
        let draft = AIProviderSettingsDraft(
            providerKind: .anthropic,
            openAIEndpoint: "http://insecure.example.test"
        )
        let issues = AIProviderSettingsReducer.validationIssues(
            draft: draft,
            configuration: configuration(providerKind: .anthropic, hasAnthropicKey: true),
            enteredKeyIsPresent: false
        )
        #expect(issues == [.invalidOpenAIEndpoint])
        #expect(issues[0].message.contains("HTTPS"))
    }

    @Test func savePlanContainsNoSecretAndBlankKeyInputMeansKeepExistingKey() {
        let openAIDraft = AIProviderSettingsDraft(providerKind: .openAICompatible, openAIModel: "gpt-custom")
        let replacementPlan = AIProviderSettingsReducer.savePlan(draft: openAIDraft, enteredKeyIsPresent: true)
        #expect(replacementPlan.settings.openAIModel == "gpt-custom")
        #expect(replacementPlan.replacementKeyProvider == .openAICompatible)
        #expect(!String(describing: replacementPlan).contains("dummy-key"))

        let keepPlan = AIProviderSettingsReducer.savePlan(draft: openAIDraft, enteredKeyIsPresent: false)
        #expect(keepPlan.replacementKeyProvider == nil)

        let noProviderPlan = AIProviderSettingsReducer.savePlan(
            draft: AIProviderSettingsDraft(providerKind: nil),
            enteredKeyIsPresent: true
        )
        #expect(noProviderPlan.replacementKeyProvider == nil)
    }

    @Test func loadSuccessPopulatesDraftWithoutSecretsAndDiscardRestoresIt() {
        let saved = configuration(
            providerKind: .openAICompatible,
            openAIModel: "gpt-custom",
            openAIEndpoint: "https://ai.example.test/v1/chat",
            anthropicModel: "claude-custom",
            hasOpenAIKey: true,
            hasAnthropicKey: true
        )
        var state = AIProviderSettingsReducer.reduce(
            AIProviderSettingsState(),
            event: .loadStarted
        )
        #expect(state.loadState == .loading)

        state = AIProviderSettingsReducer.reduce(state, event: .loadSucceeded(saved))
        #expect(state.loadState == .loaded)
        #expect(state.draft.providerKind == .openAICompatible)
        #expect(state.draft.openAIModel == "gpt-custom")
        #expect(state.draft.anthropicModel == "claude-custom")
        #expect(state.hasSavedKey(for: .openAICompatible))
        #expect(state.hasSavedKey(for: .anthropic))
        #expect(!state.isDirty)

        state = AIProviderSettingsReducer.reduce(state, event: .openAIModelChanged("changed"))
        #expect(state.isDirty)
        state = AIProviderSettingsReducer.reduce(state, event: .discardChanges)
        #expect(state.draft.openAIModel == "gpt-custom")
        #expect(!state.isDirty)
        #expect(!String(describing: state).contains("dummy-key"))
    }

    @Test func saveTransitionsIgnoreLateOrDuplicateTerminalEvents() {
        let saved = configuration(providerKind: .openAICompatible)
        var state = AIProviderSettingsReducer.reduce(
            AIProviderSettingsState(),
            event: .loadSucceeded(saved)
        )
        state = AIProviderSettingsReducer.reduce(state, event: .saveStarted)
        #expect(state.isSaving)

        let duplicateStart = AIProviderSettingsReducer.reduce(state, event: .saveStarted)
        #expect(duplicateStart == state)

        state = AIProviderSettingsReducer.reduce(state, event: .saveSucceeded(saved))
        #expect(!state.isSaving)
        #expect(state.feedback?.kind == .success)

        let lateFailure = AIProviderSettingsReducer.reduce(
            state,
            event: .saveFailed(kind: .settingsWriteFailed, configuration: nil)
        )
        #expect(lateFailure == state)
    }

    @Test func removeKeyRequiresConfirmationAndDoesNotDiscardDraftEdits() {
        let saved = configuration(
            providerKind: .openAICompatible,
            openAIModel: "saved-model",
            hasOpenAIKey: true
        )
        var state = AIProviderSettingsReducer.reduce(
            AIProviderSettingsState(),
            event: .loadSucceeded(saved)
        )
        state = AIProviderSettingsReducer.reduce(state, event: .openAIModelChanged("unsaved-model"))
        state = AIProviderSettingsReducer.reduce(state, event: .removeKeyRequested(.openAICompatible))
        #expect(state.removalConfirmation?.providerKind == .openAICompatible)
        #expect(state.removalConfirmation?.message.contains("immediately") == true)

        state = AIProviderSettingsReducer.reduce(state, event: .removeKeyCancelled)
        #expect(state.removalConfirmation == nil)

        state = AIProviderSettingsReducer.reduce(state, event: .removeKeyRequested(.openAICompatible))
        state = AIProviderSettingsReducer.reduce(state, event: .removeKeyStarted)
        #expect(state.removalConfirmation == nil)
        #expect(state.removingKeyProvider == .openAICompatible)

        let afterRemoval = configuration(
            providerKind: .openAICompatible,
            openAIModel: "saved-model",
            hasOpenAIKey: false
        )
        state = AIProviderSettingsReducer.reduce(state, event: .removeKeySucceeded(afterRemoval))
        #expect(!state.isRemovingKey)
        #expect(!state.hasSavedKey(for: .openAICompatible))
        #expect(state.draft.openAIModel == "unsaved-model")
        #expect(state.feedback?.kind == .success)
    }

    @Test func dismissalClearsOnlyTheDestructiveConfirmationState() {
        var state = AIProviderSettingsReducer.reduce(
            AIProviderSettingsState(),
            event: .loadSucceeded(configuration(providerKind: .openAICompatible, hasOpenAIKey: true))
        )
        state = AIProviderSettingsReducer.reduce(state, event: .removeKeyRequested(.openAICompatible))
        #expect(state.removalConfirmation != nil)

        let dismissed = AIProviderSettingsReducer.reduce(state, event: .dismissed)
        #expect(dismissed.removalConfirmation == nil)
        #expect(dismissed.draft == state.draft)
        #expect(dismissed.configuration == state.configuration)
    }
}
