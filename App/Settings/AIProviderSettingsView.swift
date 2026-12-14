import SwiftUI
import HomeCore

/// Reusable, shell-agnostic AI provider settings surface. Rendering is kept
/// thin: validation and save/remove decisions live in the reducer/coordinator,
/// and this view receives only non-secret state plus explicit callbacks.
struct AIProviderSettingsView: View {
    @Environment(\.sizeCategory) private var sizeCategory

    let state: AIProviderSettingsState
    let openAIModel: Binding<String>
    let openAIEndpoint: Binding<String>
    let anthropicModel: Binding<String>
    let replacementKey: Binding<String>
    let validationIssues: [AIProviderSettingsValidationIssue]
    let canSave: Bool
    let canDiscardChanges: Bool
    let onSelectProvider: (AIProviderKind?) -> Void
    let onSave: () -> Void
    let onDiscardChanges: () -> Void
    let onRequestRemoveKey: () -> Void
    let onConfirmRemoveKey: () -> Void
    let onCancelRemoveKey: () -> Void
    let onRetryLoad: () -> Void

    init(
        state: AIProviderSettingsState,
        openAIModel: Binding<String>,
        openAIEndpoint: Binding<String>,
        anthropicModel: Binding<String>,
        replacementKey: Binding<String>,
        validationIssues: [AIProviderSettingsValidationIssue],
        canSave: Bool,
        canDiscardChanges: Bool,
        onSelectProvider: @escaping (AIProviderKind?) -> Void = { _ in },
        onSave: @escaping () -> Void = {},
        onDiscardChanges: @escaping () -> Void = {},
        onRequestRemoveKey: @escaping () -> Void = {},
        onConfirmRemoveKey: @escaping () -> Void = {},
        onCancelRemoveKey: @escaping () -> Void = {},
        onRetryLoad: @escaping () -> Void = {}
    ) {
        self.state = state
        self.openAIModel = openAIModel
        self.openAIEndpoint = openAIEndpoint
        self.anthropicModel = anthropicModel
        self.replacementKey = replacementKey
        self.validationIssues = validationIssues
        self.canSave = canSave
        self.canDiscardChanges = canDiscardChanges
        self.onSelectProvider = onSelectProvider
        self.onSave = onSave
        self.onDiscardChanges = onDiscardChanges
        self.onRequestRemoveKey = onRequestRemoveKey
        self.onConfirmRemoveKey = onConfirmRemoveKey
        self.onCancelRemoveKey = onCancelRemoveKey
        self.onRetryLoad = onRetryLoad
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                header
                switch state.loadState {
                case .idle, .loading:
                    loadingPanel
                case .failed:
                    loadFailurePanel
                case .loaded:
                    loadedContent
                }
            }
            .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
            .padding(.vertical, Theme.Spacing.horizontalScreenMargin)
        }
        .background(Theme.Wallpaper.linearGradient.ignoresSafeArea())
        .accessibilityIdentifier("settings.ai")
        .alert(isPresented: removalAlertIsPresented) {
            Alert(
                title: Text(state.removalConfirmation?.title ?? "Remove saved key?"),
                message: Text(state.removalConfirmation?.message ?? "This cannot be undone."),
                primaryButton: .destructive(
                    Text(state.removalConfirmation?.confirmTitle ?? "Remove key"),
                    action: onConfirmRemoveKey
                ),
                secondaryButton: .cancel(
                    Text("Cancel"),
                    action: onCancelRemoveKey
                )
            )
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text("AI provider")
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
            Text("Choose which AI service Ask HOMEos may use to plan device commands. Keys are stored in Keychain and never shown. Saving these settings does not contact the AI provider.")
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var loadedContent: some View {
        Group {
            if let feedback = state.feedback {
                feedbackPanel(feedback)
            }
            providerSelectionPanel
            if let providerKind = state.draft.providerKind {
                switch providerKind {
                case .openAICompatible:
                    openAIConfigurationPanel
                case .anthropic:
                    anthropicConfigurationPanel
                }
                keyPanel(for: providerKind)
            }
            savePanel
        }
    }

    // MARK: - Loading states

    private var loadingPanel: some View {
        HStack(alignment: .center, spacing: Theme.PendingIndicator.ringToLabelSpacing) {
            Circle()
                .stroke(Theme.Colors.textSecondary.color, lineWidth: Theme.PendingIndicator.ringLineWidth)
                .frame(width: Theme.PendingIndicator.ringDiameter, height: Theme.PendingIndicator.ringDiameter)
                .accessibilityHidden(true)
            Text("Loading AI provider settings…")
                .font(.body)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.horizontalScreenMargin)
        .integrationPanel()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Loading AI provider settings")
        .accessibilityIdentifier("settings.ai.loading")
    }

    private var loadFailurePanel: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
                Image(systemName: SymbolCatalog.status.warningDegraded.activeName)
                    .font(.system(size: Theme.Detail.symbolSize))
                    .foregroundColor(Theme.StateColors.warning.color)
                    .frame(minWidth: Theme.HitTarget.minimum, minHeight: Theme.HitTarget.minimum)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Settings unavailable")
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                    Text(AIProviderSettingsCopy.loadFailedMessage)
                        .font(.body)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Button("Try again") {
                onRetryLoad()
            }
            .buttonStyle(.integrationAction(.primary))
            .accessibilityIdentifier("settings.ai.retryLoad")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.horizontalScreenMargin)
        .integrationPanel()
        .accessibilityIdentifier("settings.ai.loadError")
    }

    // MARK: - Feedback

    private func feedbackPanel(_ feedback: AIProviderSettingsFeedback) -> some View {
        let success = feedback.kind == .success
        let title = success ? "Settings updated" : "Settings need attention"
        return HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
            Image(systemName: success ? SymbolCatalog.status.readySuccess.activeName : SymbolCatalog.status.warningDegraded.activeName)
                .font(.system(size: Theme.Detail.symbolSize))
                .foregroundColor(success ? Theme.StateColors.success.color : Theme.StateColors.warning.color)
                .frame(minWidth: Theme.HitTarget.minimum, minHeight: Theme.HitTarget.minimum)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                Text(feedback.message)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.horizontalScreenMargin)
        .integrationPanel()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title). \(feedback.message)")
        .accessibilityIdentifier(success ? "settings.ai.status" : "settings.ai.error")
    }

    // MARK: - Provider selection

    private var providerSelectionPanel: some View {
        AIProviderSettingsSection(title: "Provider") {
            Text("Ask HOMEos stays off when no provider is selected. Changing this choice does not save anything until you choose Save.")
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)

            if TileGridLayout.isAccessibilityTextSize(sizeCategory) {
                VStack(spacing: Theme.Spacing.adjacentControlSeparation) {
                    providerChoiceButton(nil)
                    providerChoiceButton(.openAICompatible)
                    providerChoiceButton(.anthropic)
                }
                .accessibilityIdentifier("settings.ai.provider")
            } else {
                HStack(alignment: .top, spacing: Theme.Spacing.adjacentControlSeparation) {
                    providerChoiceButton(nil)
                    providerChoiceButton(.openAICompatible)
                    providerChoiceButton(.anthropic)
                }
                .accessibilityIdentifier("settings.ai.provider")
            }
        }
    }

    private func providerChoiceButton(_ providerKind: AIProviderKind?) -> some View {
        let selected = state.draft.providerKind == providerKind
        let title = providerChoiceTitle(for: providerKind)
        let detail = providerChoiceDetail(for: providerKind)
        return Button {
            onSelectProvider(providerKind)
        } label: {
            HStack(alignment: .top, spacing: Theme.Spacing.headerToContent) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail)
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.integrationAction(.secondary))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .stroke(
                    selected ? Theme.Colors.textPrimary.color : Color.clear,
                    lineWidth: selected ? Theme.Border.increaseContrastWidth : 0
                )
        )
        .disabled(state.isSaving || state.isRemovingKey)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("\(title), \(detail), provider option")
        .accessibilityIdentifier("settings.ai.provider.\(providerAccessibilitySuffix(for: providerKind))")
    }

    private func providerChoiceTitle(for providerKind: AIProviderKind?) -> String {
        switch providerKind {
        case .none:
            return "None"
        case .some(let kind):
            return AIProviderSettingsCopy.displayName(for: kind)
        }
    }

    private func providerChoiceDetail(for providerKind: AIProviderKind?) -> String {
        switch providerKind {
        case .none:
            return "Ask HOMEos stays off."
        case .some(.openAICompatible):
            return "Uses an HTTPS compatible endpoint."
        case .some(.anthropic):
            return "Uses Anthropic's HTTPS API."
        }
    }

    private func providerAccessibilitySuffix(for providerKind: AIProviderKind?) -> String {
        guard let providerKind else { return "none" }
        return providerKind.aiSettingsAccessibilitySuffix
    }

    // MARK: - Provider-specific non-secret settings

    private var openAIConfigurationPanel: some View {
        AIProviderSettingsSection(title: "OpenAI-compatible endpoint") {
            Text("Use a complete OpenAI-compatible chat completions endpoint. HTTPS is required; HTTP and incomplete addresses are not accepted.")
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)

            AIProviderTextField(
                title: "Model",
                placeholder: AIProviderConfiguration.defaultOpenAIModel,
                text: openAIModel,
                accessibilityLabel: "OpenAI-compatible model",
                accessibilityIdentifier: "settings.ai.openai.model",
                keyboardType: .asciiCapable,
                isDisabled: state.isSaving || state.isRemovingKey
            )
            Text("Leave blank to use the default model: \(AIProviderConfiguration.defaultOpenAIModel)")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)

            AIProviderTextField(
                title: "HTTPS endpoint",
                placeholder: AIProviderConfiguration.defaultOpenAIEndpoint.absoluteString,
                text: openAIEndpoint,
                accessibilityLabel: "OpenAI-compatible HTTPS endpoint",
                accessibilityIdentifier: "settings.ai.openai.endpoint",
                keyboardType: .URL,
                isDisabled: state.isSaving || state.isRemovingKey
            )
            Text("Leave blank to use the default endpoint: \(AIProviderConfiguration.defaultOpenAIEndpoint.absoluteString)")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)

            if validationIssues.contains(.invalidOpenAIEndpoint) {
                validationText(
                    AIProviderSettingsValidationIssue.invalidOpenAIEndpoint.message,
                    identifier: "settings.ai.openai.endpoint.error"
                )
            }

            Text("If a key is saved, HOMEos sends it as a Bearer credential to the configured HTTPS endpoint. Enter the endpoint explicitly; HOMEos never imports one automatically.")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var anthropicConfigurationPanel: some View {
        AIProviderSettingsSection(title: "Anthropic") {
            Text("Anthropic uses the fixed HTTPS endpoint \(AIProviderConfiguration.defaultAnthropicEndpoint.absoluteString).")
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)

            AIProviderTextField(
                title: "Model",
                placeholder: AIProviderConfiguration.defaultAnthropicModel,
                text: anthropicModel,
                accessibilityLabel: "Anthropic model",
                accessibilityIdentifier: "settings.ai.anthropic.model",
                keyboardType: .asciiCapable,
                isDisabled: state.isSaving || state.isRemovingKey
            )
            Text("Leave blank to use the default model: \(AIProviderConfiguration.defaultAnthropicModel)")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - API key occupancy and replacement

    private func keyPanel(for providerKind: AIProviderKind) -> some View {
        let providerName = AIProviderSettingsCopy.displayName(for: providerKind)
        let hasSavedKey = state.hasSavedKey(for: providerKind)
        let suffix = providerKind.aiSettingsAccessibilitySuffix
        return AIProviderSettingsSection(title: "API key") {
            HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
                Image(systemName: SymbolCatalog.status.authenticationRequired.activeName)
                    .font(.system(size: Theme.Tile.symbolSize))
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(hasSavedKey ? "A \(providerName) key is saved." : "No \(providerName) key is saved.")
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("The saved key value is never shown. Entering a replacement does not reveal it.")
                        .font(.callout)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings.ai.\(suffix).keyStatus")

            keyCopy(for: providerKind, hasSavedKey: hasSavedKey)

            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                Text("Replacement API key")
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                SecureField("Enter replacement key", text: replacementKey)
                    .textFieldStyle(.roundedBorder)
                    .frame(minHeight: Theme.HitTarget.minimum)
                    .disabled(state.isSaving || state.isRemovingKey)
                    .accessibilityLabel("Replacement \(providerName) API key")
                    .accessibilityHint(keyAccessibilityHint(for: providerKind, hasSavedKey: hasSavedKey))
                    .accessibilityIdentifier("settings.ai.\(suffix).key")
            }

            if hasSavedKey {
                if state.isRemovingKey {
                    Button("Removing \(providerName) key…") {}
                        .buttonStyle(.integrationAction(.secondary))
                        .disabled(true)
                        .accessibilityLabel("Removing \(providerName) key")
                } else {
                    Button("Remove saved \(providerName) key…") {
                        onRequestRemoveKey()
                    }
                    .buttonStyle(.integrationAction(.destructive))
                    .disabled(state.isSaving)
                    .accessibilityHint("Removes the saved key immediately after confirmation. Provider settings are not changed.")
                    .accessibilityIdentifier("settings.ai.\(suffix).removeKey")
                }
                Text("Removal is immediate after confirmation and does not save or discard unsaved provider settings edits.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func keyAccessibilityHint(for providerKind: AIProviderKind, hasSavedKey: Bool) -> String {
        if hasSavedKey {
            return "Leave empty to keep the saved key"
        }
        switch providerKind {
        case .openAICompatible:
            return "Leave empty only when the configured endpoint does not require authentication"
        case .anthropic:
            return "Enter a key before saving Anthropic as the selected provider"
        }
    }

    private func keyCopy(for providerKind: AIProviderKind, hasSavedKey: Bool) -> some View {
        let text: String
        switch providerKind {
        case .openAICompatible:
            if hasSavedKey {
                text = "Leave the replacement field empty to keep the saved key. A key is optional because some compatible HTTPS endpoints do not require authentication."
            } else {
                text = "A key is optional because some compatible HTTPS endpoints do not require authentication. Leave the field empty only when the configured endpoint does not require authentication."
            }
        case .anthropic:
            if hasSavedKey {
                text = "Anthropic requires a key. Leave the replacement field empty to keep the saved key, or enter a replacement and choose Save."
            } else {
                text = "Anthropic requires a key. Enter a key before saving Anthropic as the selected provider."
            }
        }
        return Text(text)
            .font(.callout)
            .foregroundColor(Theme.Colors.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Explicit save actions

    private var savePanel: some View {
        AIProviderSettingsSection(title: "Save settings") {
            Text("No provider, model, endpoint or replacement-key change is saved until you choose Save. Removing a saved key is a separate confirmed immediate action. Saving does not contact the AI provider, test the endpoint or validate the key with the service.")
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(Array(validationIssues.enumerated()), id: \.offset) { pair in
                validationText(
                    pair.element.message,
                    identifier: validationIdentifier(for: pair.element)
                )
            }

            Button(state.isSaving ? "Saving…" : "Save AI provider settings") {
                onSave()
            }
            .buttonStyle(.integrationAction(.primary))
            .disabled(!canSave)
            .accessibilityIdentifier("settings.ai.save")

            Button("Discard changes") {
                onDiscardChanges()
            }
            .buttonStyle(.integrationAction(.secondary))
            .disabled(!canDiscardChanges)
            .accessibilityHint("Restores the last loaded provider settings and clears the replacement key field")
            .accessibilityIdentifier("settings.ai.discard")
        }
    }

    private func validationText(_ message: String, identifier: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.headerToContent) {
            Image(systemName: SymbolCatalog.status.warningDegraded.activeName)
                .font(.footnote)
                .foregroundColor(Theme.StateColors.warning.color)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private func validationIdentifier(for issue: AIProviderSettingsValidationIssue) -> String {
        switch issue {
        case .invalidOpenAIEndpoint:
            return "settings.ai.validation.endpoint"
        case .anthropicKeyRequired:
            return "settings.ai.validation.anthropicKey"
        }
    }

    /// The setter is intentionally inert, matching the integration removal
    /// alert pattern: confirm/cancel dispatch explicitly and Alert's automatic
    /// boolean write is not treated as a destructive-choice event.
    private var removalAlertIsPresented: Binding<Bool> {
        Binding(
            get: { state.removalConfirmation != nil },
            set: { _ in }
        )
    }
}

/// Coordinator-backed feature content. A shell owns only placement; this view
/// owns initial loading, async callback hopping and the required transient-key
/// cleanup on disappearance.
struct AIProviderSettingsCoordinatorView: View {
    @ObservedObject var coordinator: AIProviderSettingsCoordinator

    var body: some View {
        AIProviderSettingsView(
            state: coordinator.state,
            openAIModel: coordinator.openAIModelBinding,
            openAIEndpoint: coordinator.openAIEndpointBinding,
            anthropicModel: coordinator.anthropicModelBinding,
            replacementKey: coordinator.replacementKeyBinding,
            validationIssues: coordinator.validationIssues,
            canSave: coordinator.canSave,
            canDiscardChanges: coordinator.canDiscardChanges,
            onSelectProvider: { providerKind in
                coordinator.selectProvider(providerKind)
            },
            onSave: {
                Task {
                    await coordinator.save()
                }
            },
            onDiscardChanges: {
                coordinator.discardChanges()
            },
            onRequestRemoveKey: {
                coordinator.requestRemoveSelectedKey()
            },
            onConfirmRemoveKey: {
                Task {
                    await coordinator.confirmRemoveKey()
                }
            },
            onCancelRemoveKey: {
                coordinator.cancelRemoveKey()
            },
            onRetryLoad: {
                Task {
                    await coordinator.reload()
                }
            }
        )
        .onAppear {
            Task {
                await coordinator.loadIfNeeded()
            }
        }
        .onDisappear {
            coordinator.dismiss()
        }
    }
}

private struct AIProviderSettingsSection<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text(title)
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.horizontalScreenMargin)
            .integrationPanel()
        }
    }
}

private struct AIProviderTextField: View {
    let title: String
    let placeholder: String
    let text: Binding<String>
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let keyboardType: UIKeyboardType
    let isDisabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text(title)
                .font(.headline)
                .foregroundColor(Theme.Colors.textPrimary.color)
            TextField(placeholder, text: text)
                .keyboardType(keyboardType)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .textFieldStyle(.roundedBorder)
                .frame(minHeight: Theme.HitTarget.minimum)
                .disabled(isDisabled)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityIdentifier(accessibilityIdentifier)
        }
    }
}
