import Foundation
import SwiftUI
import HomeCore

/// Short-lived in-memory holder for the replacement API key secure field.
/// This is not a publishable state snapshot, does not write to disk and does
/// not expose occupancy beyond booleans. The value is cleared before the first
/// backend suspension of a save, on discard/cancel, on provider switching and
/// on dismissal.
final class AIProviderKeySecretStore {
    private var value: String?

    var isOccupied: Bool {
        value?.isEmpty == false
    }

    func setSecret(_ value: String) {
        if value.isEmpty {
            self.value = nil
        } else {
            self.value = value
        }
    }

    func secret() -> String? {
        value
    }

    /// Whitespace-only input is treated as empty because the backend also
    /// trims keys. This is what makes blank input mean "keep existing key".
    func trimmedSecret() -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    func clear() {
        value = nil
    }
}

/// Shell-agnostic coordinator for the reusable AI provider settings surface.
/// Backend writes are explicit and serialized through UI-visible state. The
/// coordinator never stores API keys in `AIProviderSettingsState` and never
/// interpolates raw backend errors into user-facing feedback.
@MainActor
final class AIProviderSettingsCoordinator: ObservableObject {
    @Published private(set) var state = AIProviderSettingsState()
    /// Non-secret occupancy signal used only so SwiftUI re-evaluates validation
    /// and action enablement while the user types in the secure field.
    @Published private(set) var replacementKeyFieldIsOccupied = false

    /// Internal for hosted occupancy/clearing tests. The secret value itself
    /// remains private to the store except when crossing the narrow backend
    /// boundary during an explicit write.
    let keyStore = AIProviderKeySecretStore()

    private let backend: any AIProviderSettingsBackend
    private var reloadGeneration: UInt64 = 0

    init(backend: any AIProviderSettingsBackend) {
        self.backend = backend
    }

    private func setReplacementKeyInput(_ value: String) {
        keyStore.setSecret(value)
        replacementKeyFieldIsOccupied = keyStore.isOccupied
    }

    private func clearReplacementKeyInput() {
        keyStore.clear()
        replacementKeyFieldIsOccupied = false
    }

    // MARK: - Loading

    func loadIfNeeded() async {
        guard state.loadState == .idle else { return }
        await reload()
    }

    /// Loads the occupancy-only configuration snapshot. Errors are deliberately
    /// discarded after classification as a safe load failure; their raw text is
    /// never copied into state.
    func reload() async {
        // A snapshot reload must not race an explicit write and resurrect a
        // second save path by clearing the in-flight state. The surface does
        // not offer reload during save/removal; keep the same guard here so a
        // future shell caller cannot accidentally bypass that serialization.
        guard !state.isSaving, !state.isRemovingKey else { return }
        reloadGeneration &+= 1
        let generation = reloadGeneration
        state = AIProviderSettingsReducer.reduce(state, event: .loadStarted)
        do {
            let configuration = try await backend.aiProviderConfiguration()
            guard generation == reloadGeneration else { return }
            state = AIProviderSettingsReducer.reduce(state, event: .loadSucceeded(configuration))
        } catch {
            guard generation == reloadGeneration else { return }
            state = AIProviderSettingsReducer.reduce(state, event: .loadFailed)
        }
    }

    // MARK: - Bindings and edit events

    var openAIModelBinding: Binding<String> {
        Binding(
            get: { self.state.draft.openAIModel },
            set: { self.updateOpenAIModel($0) }
        )
    }

    var openAIEndpointBinding: Binding<String> {
        Binding(
            get: { self.state.draft.openAIEndpoint },
            set: { self.updateOpenAIEndpoint($0) }
        )
    }

    var anthropicModelBinding: Binding<String> {
        Binding(
            get: { self.state.draft.anthropicModel },
            set: { self.updateAnthropicModel($0) }
        )
    }

    var replacementKeyBinding: Binding<String> {
        Binding(
            get: { self.keyStore.secret() ?? "" },
            set: { self.setReplacementKeyInput($0) }
        )
    }

    func selectProvider(_ providerKind: AIProviderKind?) {
        guard state.draft.providerKind != providerKind else { return }
        // A secure-field value must never be applied accidentally to a
        // different provider after a selection change.
        clearReplacementKeyInput()
        state = AIProviderSettingsReducer.reduce(state, event: .providerSelected(providerKind))
    }

    func updateOpenAIModel(_ value: String) {
        state = AIProviderSettingsReducer.reduce(state, event: .openAIModelChanged(value))
    }

    func updateOpenAIEndpoint(_ value: String) {
        state = AIProviderSettingsReducer.reduce(state, event: .openAIEndpointChanged(value))
    }

    func updateAnthropicModel(_ value: String) {
        state = AIProviderSettingsReducer.reduce(state, event: .anthropicModelChanged(value))
    }

    var enteredKeyIsPresent: Bool {
        keyStore.trimmedSecret() != nil
    }

    var validationIssues: [AIProviderSettingsValidationIssue] {
        AIProviderSettingsReducer.validationIssues(
            draft: state.draft,
            configuration: state.configuration,
            enteredKeyIsPresent: enteredKeyIsPresent
        )
    }

    var canSave: Bool {
        state.loadState == .loaded
            && !state.isSaving
            && !state.isRemovingKey
            && validationIssues.isEmpty
    }

    var canDiscardChanges: Bool {
        state.loadState == .loaded
            && !state.isSaving
            && !state.isRemovingKey
            && (state.isDirty || keyStore.isOccupied)
    }

    /// Explicit cancellation of local edits. Besides resetting non-secret
    /// draft fields, this is one of the required transient-key clearing paths.
    func discardChanges() {
        clearReplacementKeyInput()
        state = AIProviderSettingsReducer.reduce(state, event: .discardChanges)
    }

    /// Dismissal path for the future shell/parent. It clears the transient key
    /// and stale destructive confirmation without implicitly cancelling an
    /// already-started backend write.
    func dismiss() {
        clearReplacementKeyInput()
        state = AIProviderSettingsReducer.reduce(state, event: .dismissed)
    }

    // MARK: - Explicit save

    /// Saves non-secret settings first, then writes at most one replacement
    /// key. This order lets backend endpoint validation fail before Keychain is
    /// mutated. The reverse ordering would risk changing a secret while the
    /// coherent settings write failed. Because the stores are separate, the
    /// key-write failure copy explicitly says the completed settings write was
    /// not undone; it never claims rollback.
    func save() async {
        guard state.loadState == .loaded, !state.isSaving, !state.isRemovingKey else { return }
        let replacementKey = keyStore.trimmedSecret()
        let issues = AIProviderSettingsReducer.validationIssues(
            draft: state.draft,
            configuration: state.configuration,
            enteredKeyIsPresent: replacementKey != nil
        )
        guard issues.isEmpty else { return }
        let plan = AIProviderSettingsReducer.savePlan(
            draft: state.draft,
            enteredKeyIsPresent: replacementKey != nil
        )
        let configurationBeforeSave = state.configuration

        // The local constant carries the value into the backend call below;
        // the visible/transient store is cleared before the first suspension.
        clearReplacementKeyInput()
        state = AIProviderSettingsReducer.reduce(state, event: .saveStarted)

        do {
            try await backend.updateAIProviderSettings(plan.settings)
        } catch {
            state = AIProviderSettingsReducer.reduce(
                state,
                event: .saveFailed(
                    kind: settingsFailureKind(for: error),
                    configuration: nil
                )
            )
            return
        }

        if let providerKind = plan.replacementKeyProvider, let replacementKey {
            do {
                try await backend.setAIProviderAPIKey(replacementKey, for: providerKind)
            } catch {
                let refreshedConfiguration = try? await backend.aiProviderConfiguration()
                state = AIProviderSettingsReducer.reduce(
                    state,
                    event: .saveFailed(
                        kind: .keyWriteFailed,
                        configuration: refreshedConfiguration ?? configurationAfterSettingsWrite(
                            base: configurationBeforeSave,
                            settings: plan.settings
                        )
                    )
                )
                return
            }
        }

        do {
            let configuration = try await backend.aiProviderConfiguration()
            state = AIProviderSettingsReducer.reduce(state, event: .saveSucceeded(configuration))
        } catch {
            state = AIProviderSettingsReducer.reduce(
                state,
                event: .saveFailed(
                    kind: .refreshFailed,
                    configuration: configurationAfterCompletedSave(
                        base: configurationBeforeSave,
                        settings: plan.settings,
                        replacementKeyProvider: plan.replacementKeyProvider
                    )
                )
            )
        }
    }

    // MARK: - Explicit immediate key removal

    func requestRemoveSelectedKey() {
        guard let providerKind = state.draft.providerKind else { return }
        state = AIProviderSettingsReducer.reduce(state, event: .removeKeyRequested(providerKind))
    }

    func cancelRemoveKey() {
        // Cancelling any destructive/key-editing path is also a safe point to
        // drop unsent secure-field input. Non-secret draft edits are retained.
        clearReplacementKeyInput()
        state = AIProviderSettingsReducer.reduce(state, event: .removeKeyCancelled)
    }

    /// Removes the selected provider's saved key immediately after the alert
    /// confirmation. This is intentionally independent of the non-secret draft
    /// save: the confirmation copy says exactly that, so it is not hidden
    /// autosave behaviour. Provider/model/endpoint edits remain unsaved.
    func confirmRemoveKey() async {
        guard let confirmation = state.removalConfirmation else { return }
        let configurationBeforeRemoval = state.configuration
        clearReplacementKeyInput()
        state = AIProviderSettingsReducer.reduce(state, event: .removeKeyStarted)
        guard state.removingKeyProvider == confirmation.providerKind else { return }

        do {
            try await backend.setAIProviderAPIKey(nil, for: confirmation.providerKind)
        } catch {
            let refreshedConfiguration = try? await backend.aiProviderConfiguration()
            state = AIProviderSettingsReducer.reduce(
                state,
                event: .removeKeyFailed(
                    kind: .removalWriteFailed,
                    configuration: refreshedConfiguration
                )
            )
            return
        }

        do {
            let configuration = try await backend.aiProviderConfiguration()
            state = AIProviderSettingsReducer.reduce(state, event: .removeKeySucceeded(configuration))
        } catch {
            state = AIProviderSettingsReducer.reduce(
                state,
                event: .removeKeyFailed(
                    kind: .refreshFailed,
                    configuration: configurationAfterCompletedKeyRemoval(
                        base: configurationBeforeRemoval,
                        providerKind: confirmation.providerKind
                    )
                )
            )
        }
    }

    private func configurationAfterSettingsWrite(
        base: AIProviderConfiguration?,
        settings: AIProviderSettings
    ) -> AIProviderConfiguration? {
        guard var configuration = base else { return nil }
        configuration.settings = settings
        return configuration
    }

    private func configurationAfterCompletedSave(
        base: AIProviderConfiguration?,
        settings: AIProviderSettings,
        replacementKeyProvider: AIProviderKind?
    ) -> AIProviderConfiguration? {
        guard var configuration = configurationAfterSettingsWrite(base: base, settings: settings) else {
            return nil
        }
        switch replacementKeyProvider {
        case .openAICompatible:
            configuration.hasOpenAIAPIKey = true
        case .anthropic:
            configuration.hasAnthropicAPIKey = true
        case nil:
            break
        }
        return configuration
    }

    private func configurationAfterCompletedKeyRemoval(
        base: AIProviderConfiguration?,
        providerKind: AIProviderKind
    ) -> AIProviderConfiguration? {
        guard var configuration = base else { return nil }
        switch providerKind {
        case .openAICompatible:
            configuration.hasOpenAIAPIKey = false
        case .anthropic:
            configuration.hasAnthropicAPIKey = false
        }
        return configuration
    }

    private func settingsFailureKind(for error: Error) -> AIProviderSettingsSaveFailureKind {
        if let coreError = error as? HomeCoreError,
           case .commandRejected(let message) = coreError {
            let lowercased = message.lowercased()
            if lowercased.contains("endpoint") || lowercased.contains("https") {
                return .endpointRejected
            }
        }
        return .settingsWriteFailed
    }
}

/// Convenience owner for the later shell settings destination. It keeps the
/// coordinator alive for the destination while leaving navigation/sidebar
/// placement entirely to the shell PR.
struct AIProviderSettingsFeatureView: View {
    @StateObject private var coordinator: AIProviderSettingsCoordinator

    init(backend: any AIProviderSettingsBackend) {
        _coordinator = StateObject(wrappedValue: AIProviderSettingsCoordinator(backend: backend))
    }

    var body: some View {
        AIProviderSettingsCoordinatorView(coordinator: coordinator)
    }
}
