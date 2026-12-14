import Foundation
import Testing
import HomeCore
@testable import HOMEos

/// Coordinator coverage with a scripted in-memory backend. These tests never
/// contact an AI provider or network service; every key-shaped value is a
/// clearly dummy test value.
struct AIProviderSettingsCoordinatorTests {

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

    @MainActor @Test func initialLoadPresentsSelectionFieldsAndKeyOccupancyOnly() async {
        let backend = FakeAIProviderSettingsBackend(
            configuration: configuration(
                providerKind: .openAICompatible,
                openAIModel: "gpt-custom",
                openAIEndpoint: "https://ai.example.test/v1/chat",
                anthropicModel: "claude-custom",
                hasOpenAIKey: true,
                hasAnthropicKey: false
            )
        )
        let coordinator = AIProviderSettingsCoordinator(backend: backend)

        await coordinator.reload()

        #expect(coordinator.state.loadState == .loaded)
        #expect(coordinator.state.draft.providerKind == .openAICompatible)
        #expect(coordinator.state.draft.openAIModel == "gpt-custom")
        #expect(coordinator.state.draft.openAIEndpoint == "https://ai.example.test/v1/chat")
        #expect(coordinator.state.draft.anthropicModel == "claude-custom")
        #expect(coordinator.state.hasSavedKey(for: .openAICompatible))
        #expect(!coordinator.state.hasSavedKey(for: .anthropic))
        #expect(!coordinator.keyStore.isOccupied)
        #expect(!coordinator.replacementKeyFieldIsOccupied)
    }

    @MainActor @Test func loadFailureIsSafeAndRetryCanRecover() async {
        let backend = FakeAIProviderSettingsBackend(configuration: configuration(providerKind: .openAICompatible))
        await backend.setLoadFailure(.persistence("sqlite backend detail raw-secret https://internal.example.test"))
        let coordinator = AIProviderSettingsCoordinator(backend: backend)

        await coordinator.reload()

        #expect(coordinator.state.loadState == .failed)
        let failedDescription = String(describing: coordinator.state)
        #expect(!failedDescription.contains("raw-secret"))
        #expect(!failedDescription.contains("https://internal.example.test"))

        await backend.setLoadFailure(nil)
        await coordinator.reload()
        #expect(coordinator.state.loadState == .loaded)
        #expect(coordinator.state.draft.providerKind == .openAICompatible)
    }

    @MainActor @Test func savingSelectedProviderPreservesOtherProviderNonSecretSettings() async {
        let backend = FakeAIProviderSettingsBackend(
            configuration: configuration(
                providerKind: .openAICompatible,
                openAIModel: "gpt-custom",
                openAIEndpoint: "https://ai.example.test/v1/chat",
                anthropicModel: "claude-before",
                hasAnthropicKey: true
            )
        )
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.updateOpenAIModel("gpt-hidden-edit")
        coordinator.selectProvider(.anthropic)
        coordinator.updateAnthropicModel("claude-after")
        let writesBeforeExplicitSave = await backend.updatedSettings
        #expect(writesBeforeExplicitSave.isEmpty)
        await coordinator.save()

        let writes = await backend.updatedSettings
        #expect(writes.count == 1)
        #expect(writes[0].providerKind == .anthropic)
        #expect(writes[0].openAIModel == "gpt-hidden-edit")
        #expect(writes[0].openAIEndpoint == "https://ai.example.test/v1/chat")
        #expect(writes[0].anthropicModel == "claude-after")
        let keyWrites = await backend.keyWrites
        #expect(keyWrites.isEmpty)
        #expect(coordinator.state.feedback?.kind == .success)
    }

    @MainActor @Test func blankModelAndEndpointFieldsSaveAsProviderDefaults() async {
        let backend = FakeAIProviderSettingsBackend(
            configuration: configuration(
                providerKind: .openAICompatible,
                openAIModel: "gpt-custom",
                openAIEndpoint: "https://ai.example.test/v1/chat",
                anthropicModel: "claude-custom"
            )
        )
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.updateOpenAIModel("  ")
        coordinator.updateOpenAIEndpoint("\n")
        coordinator.updateAnthropicModel("")
        await coordinator.save()

        let writes = await backend.updatedSettings
        #expect(writes.count == 1)
        #expect(writes[0].openAIModel == nil)
        #expect(writes[0].openAIEndpoint == nil)
        #expect(writes[0].anthropicModel == nil)
        #expect(coordinator.state.draft.openAIModel.isEmpty)
        #expect(coordinator.state.draft.openAIEndpoint.isEmpty)
        #expect(coordinator.state.feedback?.message == AIProviderSettingsCopy.saveSucceededMessage)
    }

    @MainActor @Test func emptyReplacementKeyMeansKeepExistingKey() async {
        let backend = FakeAIProviderSettingsBackend(
            configuration: configuration(providerKind: .openAICompatible, hasOpenAIKey: true)
        )
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()

        await coordinator.save()

        let keyWrites = await backend.keyWrites
        #expect(keyWrites.isEmpty)
        #expect(coordinator.state.hasSavedKey(for: .openAICompatible))
        #expect(coordinator.state.feedback?.kind == .success)
    }

    @MainActor @Test func whitespaceOnlyReplacementKeyAlsoMeansKeepExistingKey() async {
        let backend = FakeAIProviderSettingsBackend(
            configuration: configuration(providerKind: .openAICompatible, hasOpenAIKey: true)
        )
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.replacementKeyBinding.wrappedValue = "  \n\t"
        await coordinator.save()

        let keyWrites = await backend.keyWrites
        #expect(keyWrites.isEmpty)
        #expect(!coordinator.keyStore.isOccupied)
        #expect(!coordinator.replacementKeyFieldIsOccupied)
    }

    @MainActor @Test func replacementKeyIsWrittenOnceAndClearedImmediatelyFromTransientInput() async {
        let backend = FakeAIProviderSettingsBackend(
            configuration: configuration(providerKind: .openAICompatible, hasOpenAIKey: false)
        )
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.replacementKeyBinding.wrappedValue = " dummy-openai-key \n"
        #expect(coordinator.keyStore.isOccupied)
        #expect(coordinator.replacementKeyFieldIsOccupied)

        await coordinator.save()

        let keyWrites = await backend.keyWrites
        #expect(keyWrites == [.init(providerKind: .openAICompatible, apiKey: "dummy-openai-key")])
        let operations = await backend.operations
        #expect(operations == [
            .updateSettings(AIProviderSettings(providerKind: .openAICompatible)),
            .writeKey(.init(providerKind: .openAICompatible, apiKey: "dummy-openai-key"))
        ])
        #expect(!coordinator.keyStore.isOccupied)
        #expect(!coordinator.replacementKeyFieldIsOccupied)
        #expect(coordinator.state.hasSavedKey(for: .openAICompatible))
        #expect(!String(describing: coordinator.state).contains("dummy-openai-key"))
        #expect(!String(describing: coordinator.state.feedback).contains("dummy-openai-key"))
    }

    @MainActor @Test func discardDismissAndProviderSwitchClearTransientKey() async {
        let backend = FakeAIProviderSettingsBackend(configuration: configuration(providerKind: .openAICompatible))
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.replacementKeyBinding.wrappedValue = "dummy-discard-key"
        coordinator.discardChanges()
        #expect(!coordinator.keyStore.isOccupied)

        coordinator.replacementKeyBinding.wrappedValue = "dummy-dismiss-key"
        coordinator.dismiss()
        #expect(!coordinator.keyStore.isOccupied)

        coordinator.replacementKeyBinding.wrappedValue = "dummy-switch-key"
        coordinator.selectProvider(.anthropic)
        #expect(!coordinator.keyStore.isOccupied)
        #expect(!coordinator.replacementKeyFieldIsOccupied)
        #expect(!String(describing: coordinator.state).contains("dummy-switch-key"))
    }

    @MainActor @Test func removeSavedKeyRequiresConfirmationAndPreservesUnsavedDraftEdits() async {
        let backend = FakeAIProviderSettingsBackend(
            configuration: configuration(
                providerKind: .openAICompatible,
                openAIModel: "saved-model",
                hasOpenAIKey: true
            )
        )
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()
        coordinator.updateOpenAIModel("unsaved-model")

        coordinator.requestRemoveSelectedKey()
        #expect(coordinator.state.removalConfirmation?.providerKind == .openAICompatible)
        #expect(coordinator.state.removalConfirmation?.message.contains("immediately") == true)
        let writesBeforeConfirmation = await backend.keyWrites
        #expect(writesBeforeConfirmation.isEmpty)

        await coordinator.confirmRemoveKey()

        let keyWrites = await backend.keyWrites
        #expect(keyWrites == [.init(providerKind: .openAICompatible, apiKey: nil)])
        #expect(!coordinator.state.hasSavedKey(for: .openAICompatible))
        #expect(coordinator.state.draft.openAIModel == "unsaved-model")
        #expect(coordinator.state.feedback?.message == AIProviderSettingsCopy.keyRemovalSucceededMessage(for: .openAICompatible))
    }

    @MainActor @Test func cancellingRemoveKeyDoesNotRemoveKeyAndClearsTransientInput() async {
        let backend = FakeAIProviderSettingsBackend(
            configuration: configuration(providerKind: .openAICompatible, hasOpenAIKey: true)
        )
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()
        coordinator.replacementKeyBinding.wrappedValue = "dummy-cancel-remove-key"

        coordinator.requestRemoveSelectedKey()
        coordinator.cancelRemoveKey()

        #expect(coordinator.state.removalConfirmation == nil)
        let keyWrites = await backend.keyWrites
        #expect(keyWrites.isEmpty)
        #expect(coordinator.state.hasSavedKey(for: .openAICompatible))
        #expect(!coordinator.keyStore.isOccupied)
    }

    @MainActor @Test func anthropicSelectionRequiresSavedOrNewKeyBeforeSaving() async {
        let backend = FakeAIProviderSettingsBackend(configuration: configuration(providerKind: nil))
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.selectProvider(.anthropic)
        #expect(coordinator.validationIssues == [.anthropicKeyRequired])
        #expect(!coordinator.canSave)
        await coordinator.save()
        let blockedSettingsWrites = await backend.updatedSettings
        let blockedKeyWrites = await backend.keyWrites
        #expect(blockedSettingsWrites.isEmpty)
        #expect(blockedKeyWrites.isEmpty)

        coordinator.replacementKeyBinding.wrappedValue = "dummy-anthropic-key"
        #expect(coordinator.validationIssues.isEmpty)
        #expect(coordinator.canSave)
        await coordinator.save()

        let writes = await backend.updatedSettings
        #expect(writes.count == 1)
        #expect(writes[0].providerKind == .anthropic)
        let keyWrites = await backend.keyWrites
        #expect(keyWrites == [.init(providerKind: .anthropic, apiKey: "dummy-anthropic-key")])
    }

    @MainActor @Test func invalidEndpointBlocksSaveLocallyBeforeBackendWrite() async {
        let backend = FakeAIProviderSettingsBackend(configuration: configuration(providerKind: .openAICompatible))
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.updateOpenAIEndpoint("http://insecure.example.test/v1/chat")
        #expect(coordinator.validationIssues == [.invalidOpenAIEndpoint])
        #expect(!coordinator.canSave)
        await coordinator.save()
        let blockedWrites = await backend.updatedSettings
        #expect(blockedWrites.isEmpty)

        coordinator.updateOpenAIEndpoint("https://secure.example.test/v1/chat")
        #expect(coordinator.validationIssues.isEmpty)
        #expect(coordinator.canSave)
        await coordinator.save()
        let writes = await backend.updatedSettings
        #expect(writes.count == 1)
        #expect(writes[0].openAIEndpoint == "https://secure.example.test/v1/chat")
    }

    @MainActor @Test func duplicateSaveWhileInFlightDoesNotWriteTwice() async {
        let backend = FakeAIProviderSettingsBackend(configuration: configuration(providerKind: .openAICompatible))
        await backend.pauseNextSettingsUpdate()
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()

        let firstSave = Task {
            await coordinator.save()
        }
        var observedFirstWrite = false
        for _ in 0..<100 {
            let currentWrites = await backend.updatedSettings
            if currentWrites.count == 1 {
                observedFirstWrite = true
                break
            }
            await Task.yield()
        }
        #expect(observedFirstWrite)
        #expect(coordinator.state.isSaving)

        let secondSave = Task {
            await coordinator.save()
        }
        await secondSave.value
        let writesAfterDuplicate = await backend.updatedSettings
        #expect(writesAfterDuplicate.count == 1)

        await backend.releasePausedSettingsUpdate()
        await firstSave.value
        let finalWrites = await backend.updatedSettings
        #expect(finalWrites.count == 1)
        #expect(!coordinator.state.isSaving)
        #expect(coordinator.state.feedback?.kind == .success)
    }

    @MainActor @Test func settingsFailureCopyDoesNotLeakRawBackendDetailsAndNoKeyIsWritten() async {
        let backend = FakeAIProviderSettingsBackend(configuration: configuration(providerKind: .openAICompatible))
        await backend.setUpdateFailure(.persistence("database raw-secret bearer-token https://internal.example.test"))
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()
        coordinator.replacementKeyBinding.wrappedValue = "dummy-unwritten-key"

        await coordinator.save()

        #expect(coordinator.state.feedback?.kind == .failure)
        #expect(coordinator.state.feedback?.message == "AI provider settings couldn't be saved. No API key changes were made. Try again.")
        let keyWrites = await backend.keyWrites
        #expect(keyWrites.isEmpty)
        #expect(!coordinator.keyStore.isOccupied)
        let feedbackDescription = String(describing: coordinator.state.feedback)
        #expect(!feedbackDescription.contains("raw-secret"))
        #expect(!feedbackDescription.contains("bearer-token"))
        #expect(!feedbackDescription.contains("https://internal.example.test"))
        #expect(!feedbackDescription.contains("dummy-unwritten-key"))
    }

    @MainActor @Test func backendEndpointRejectionUsesSafeAuthoritativeHTTPSCopy() async {
        let backend = FakeAIProviderSettingsBackend(configuration: configuration(providerKind: .openAICompatible))
        await backend.setUpdateFailure(.commandRejected("AI provider endpoint must use HTTPS; raw-secret"))
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()

        await coordinator.save()

        #expect(coordinator.state.feedback?.message == "The endpoint couldn't be saved. Use a complete HTTPS endpoint. No API key changes were made.")
        #expect(!String(describing: coordinator.state.feedback).contains("raw-secret"))
    }

    @MainActor @Test func keyWriteFailureCopyIsTruthfulAboutNonAtomicPartialSaveAndDoesNotLeak() async {
        let backend = FakeAIProviderSettingsBackend(configuration: configuration(providerKind: .openAICompatible))
        await backend.setKeyWriteFailure(.persistence("keychain raw-secret https://keychain.internal"))
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()
        coordinator.updateOpenAIModel("saved-before-key-failure")
        coordinator.replacementKeyBinding.wrappedValue = "dummy-failed-key"

        await coordinator.save()

        let settingsWrites = await backend.updatedSettings
        let keyWrites = await backend.keyWrites
        #expect(settingsWrites.count == 1)
        #expect(keyWrites == [.init(providerKind: .openAICompatible, apiKey: "dummy-failed-key")])
        #expect(coordinator.state.feedback?.kind == .failure)
        #expect(coordinator.state.feedback?.message == "Provider, model and endpoint settings were saved, but the replacement key couldn't be stored. HOMEos did not undo those settings. Check the key status and try again.")
        #expect(coordinator.state.draft.openAIModel == "saved-before-key-failure")
        #expect(!coordinator.keyStore.isOccupied)
        let feedbackDescription = String(describing: coordinator.state.feedback)
        #expect(!feedbackDescription.contains("raw-secret"))
        #expect(!feedbackDescription.contains("https://keychain.internal"))
        #expect(!feedbackDescription.contains("dummy-failed-key"))
    }

    @MainActor @Test func removeKeyFailureCopyDoesNotLeakRawBackendDetails() async {
        let backend = FakeAIProviderSettingsBackend(
            configuration: configuration(providerKind: .openAICompatible, hasOpenAIKey: true)
        )
        await backend.setKeyWriteFailure(.persistence("delete failed raw-secret https://keychain.internal"))
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.requestRemoveSelectedKey()
        await coordinator.confirmRemoveKey()

        #expect(coordinator.state.feedback?.kind == .failure)
        #expect(coordinator.state.feedback?.message == "HOMEos couldn't confirm removal of the saved OpenAI-compatible key. Provider, model and endpoint settings were not changed. Check the key status and try again.")
        #expect(coordinator.state.hasSavedKey(for: .openAICompatible))
        let feedbackDescription = String(describing: coordinator.state.feedback)
        #expect(!feedbackDescription.contains("raw-secret"))
        #expect(!feedbackDescription.contains("https://keychain.internal"))
    }

    @MainActor @Test func saveRefreshFailureStillReflectsCompletedWritesWithoutClaimingReRead() async {
        let backend = FakeAIProviderSettingsBackend(configuration: configuration(providerKind: .openAICompatible))
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()
        coordinator.updateOpenAIModel("gpt-after-refresh-failure")
        coordinator.replacementKeyBinding.wrappedValue = "dummy-refresh-key"
        await backend.setLoadFailure(.persistence("re-read raw-secret"))

        await coordinator.save()

        #expect(coordinator.state.feedback?.kind == .failure)
        #expect(coordinator.state.feedback?.message == "AI provider settings were saved, but HOMEos couldn't re-read the saved status. Visible values reflect the completed write.")
        #expect(coordinator.state.configuration?.settings.openAIModel == "gpt-after-refresh-failure")
        #expect(coordinator.state.hasSavedKey(for: .openAICompatible))
        #expect(coordinator.state.draft.openAIModel == "gpt-after-refresh-failure")
        #expect(!String(describing: coordinator.state.feedback).contains("raw-secret"))
    }

    @MainActor @Test func removeKeyRefreshFailureStillReflectsCompletedRemovalWithoutChangingDraft() async {
        let backend = FakeAIProviderSettingsBackend(
            configuration: configuration(
                providerKind: .openAICompatible,
                openAIModel: "saved-model",
                hasOpenAIKey: true
            )
        )
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()
        coordinator.updateOpenAIModel("unsaved-model")
        await backend.setLoadFailure(.persistence("re-read raw-secret"))

        coordinator.requestRemoveSelectedKey()
        await coordinator.confirmRemoveKey()

        #expect(coordinator.state.feedback?.kind == .failure)
        #expect(coordinator.state.feedback?.message == "The OpenAI-compatible key was removed, but HOMEos couldn't re-read the saved status. Visible key status reflects the completed removal. Provider, model and endpoint settings were not changed.")
        #expect(!coordinator.state.hasSavedKey(for: .openAICompatible))
        #expect(coordinator.state.draft.openAIModel == "unsaved-model")
        #expect(!String(describing: coordinator.state.feedback).contains("raw-secret"))
    }

    @MainActor @Test func publishedConfigurationStateNeverContainsReplacementSecret() async {
        let backend = FakeAIProviderSettingsBackend(configuration: configuration(providerKind: .openAICompatible))
        let coordinator = AIProviderSettingsCoordinator(backend: backend)
        await coordinator.reload()

        coordinator.replacementKeyBinding.wrappedValue = "super-sensitive-dummy-key"
        #expect(!String(describing: coordinator.state).contains("super-sensitive-dummy-key"))
        #expect(!String(describing: coordinator.keyStore).contains("super-sensitive-dummy-key"))

        await coordinator.save()
        #expect(!String(describing: coordinator.state).contains("super-sensitive-dummy-key"))
        #expect(!String(describing: coordinator.state.configuration).contains("super-sensitive-dummy-key"))
        #expect(!String(describing: coordinator.state.feedback).contains("super-sensitive-dummy-key"))
    }
}
