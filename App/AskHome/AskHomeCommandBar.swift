import SwiftUI
import HomeCore
import UIKit

/// Floating one-shot Ask HOMEos command bar.
///
/// This is deliberately a compact command entry plus bounded proposal review
/// surface — not a chat feed, conversational memory UI or peer-level tab. All
/// propose/approve/reject/pending behavior belongs to `AskHomeCoordinator` and
/// its injected operations. The view renders static bounded progress copy only;
/// it contains no indeterminate spinner or continuous animation.
struct AskHomeCommandBar: View {
    @ObservedObject var coordinator: AskHomeCoordinator
    var onShowActivity: (() -> Void)?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.sizeCategory) private var sizeCategory
    @AccessibilityFocusState private var accessibilityFocus: AskHomeAccessibilityFocusPart?
    @State private var promptEditorHeight = AskHomeBarMetrics.inputMinimumHeight

    /// Native iPadOS-15-safe Increase Contrast environment value.
    private var increaseContrast: Bool {
        switch colorSchemeContrast {
        case .increased: return true
        case .standard: return false
        @unknown default: return false
        }
    }

    init(
        coordinator: AskHomeCoordinator,
        onShowActivity: (() -> Void)? = nil
    ) {
        self._coordinator = ObservedObject(wrappedValue: coordinator)
        self.onShowActivity = onShowActivity
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            statePanel
            if showsInput {
                inputRow
                    .transition(.identity)
            }
        }
        .padding(AskHomeBarMetrics.contentPadding)
        .background(barBackground)
        .overlay(barBorder)
        .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
        .padding(.bottom, AskHomeBarMetrics.baseBottomPadding)
        // Only the compact rendered bar and its normal baseline gap reserve
        // dashboard space. iPadOS 15 already supplies keyboard avoidance through
        // the keyboard safe area; adding a second geometric offset here double-
        // lifts the bar above the visible window in landscape.
        .measureAskHomeBarHeight()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("askHome.commandBar")
        .onChange(of: coordinator.phase) { phase in
            handleAccessibilityPhaseChange(phase)
        }
    }

    // MARK: - Command entry

    private var inputRow: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.tileInternalPadding) {
            Image(systemName: SymbolCatalog.spec(for: .lightEffect).activeName)
                .font(.body)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .accessibilityHidden(true)

            ZStack(alignment: .topLeading) {
                AskHomePromptEditor(
                    text: $coordinator.prompt,
                    isEnabled: !coordinator.isBusy,
                    accessibilityLabel: "Ask HOMEos command",
                    accessibilityHint: "Type a one-shot device command. Press Return or Send.",
                    onHeightChange: { measuredHeight in
                        guard abs(promptEditorHeight - measuredHeight) > 0.5 else { return }
                        promptEditorHeight = measuredHeight
                    },
                    onReturnKey: {
                        _ = coordinator.submitPrompt()
                    }
                )
                // UIViewRepresentable intrinsic heights are not reliable enough
                // inside this greedy overlay on iPadOS 15. The editor measures
                // its wrapped text and reports a bounded height explicitly.
                .frame(height: promptEditorHeight)
                .accessibilityFocused($accessibilityFocus, equals: .promptEditor)

                if coordinator.prompt.isEmpty {
                    Text("Ask HOMEos to control devices")
                        .font(.body)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .padding(.top, AskHomeBarMetrics.promptTextVerticalInset)
                        .padding(.leading, Theme.Spacing.tileInternalPadding)
                        .padding(.trailing, Theme.Spacing.tileInternalPadding)
                        .fixedSize(horizontal: false, vertical: true)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            // Give the multiline editor the flexible portion of the row before
            // UIKit content sizing can propose an unwrapped width. Without this
            // constraint the Send button can be laid out beyond the compact
            // landscape detail width even though it remains in the accessibility
            // tree.
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(Theme.Colors.surface.color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .stroke(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
            )

            AskHomeBarActionButton(
                title: "Send",
                prominent: true,
                isEnabled: coordinator.canSubmit,
                accessibilityLabel: "Send one-shot command",
                action: {
                    _ = coordinator.submitPrompt()
                }
            )
        }
        .frame(minWidth: Theme.HitTarget.minimum, minHeight: Theme.HitTarget.minimum)
    }

    private var showsInput: Bool {
        switch coordinator.phase {
        case .confirmationRequired, .approving, .rejecting:
            return false
        case .idle, .proposing, .completed, .failed:
            return true
        }
    }

    // MARK: - Bounded state panels

    @ViewBuilder private var statePanel: some View {
        switch coordinator.phase {
        case .idle:
            EmptyView()
        case .proposing:
            progressPanel(
                title: "Checking devices…",
                message: "HOMEos is preparing one proposal. Nothing runs automatically."
            )
        case .confirmationRequired(let state):
            confirmationPanel(state, mode: .reviewing)
        case .approving(let state):
            confirmationPanel(state, mode: .approving)
        case .rejecting(let state):
            confirmationPanel(state, mode: .rejecting)
        case .completed(let completion):
            completionPanel(completion)
        case .failed(let failure):
            failurePanel(failure)
        }
    }

    private func progressPanel(title: String, message: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.tileInternalPadding) {
            Image(systemName: SymbolCatalog.spec(for: .lightEffect).activeName)
                .font(.body)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                Text(title)
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                Text(message)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.identity)
        .accessibilityElement(children: .combine)
    }

    private enum ConfirmationPanelMode {
        case reviewing
        case approving
        case rejecting

        var isBusy: Bool {
            self != .reviewing
        }

        var busyText: String {
            switch self {
            case .reviewing: return ""
            case .approving: return "Applying approved actions…"
            case .rejecting: return "Rejecting proposal…"
            }
        }
    }

    private func confirmationPanel(_ state: AskHomeConfirmationState, mode: ConfirmationPanelMode) -> some View {
        let presentation = state.presentation
        return VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.tileInternalPadding) {
                Text("Review proposed actions")
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($accessibilityFocus, equals: .confirmationPanel)
                Spacer(minLength: Theme.Spacing.headerToContent)
                if let queueText = presentation.queueText {
                    Text(queueText)
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !presentation.modelSummary.isEmpty {
                Text(presentation.modelSummary)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    // The model summary is secondary context, not approval
                    // authority. It is already length-bounded during mapping;
                    // cap its visual footprint while the exact action rows
                    // below remain untruncated and scrollable.
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(presentation.reasonText)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)

            exactActionList(presentation.actions)

            HStack(spacing: Theme.Spacing.headerToContent) {
                Image(systemName: SymbolCatalog.status.staleHistoryDelayed.activeName)
                    .font(.footnote)
                    .foregroundColor(presentation.isExpired ? Theme.StateColors.warning.color : Theme.Colors.textSecondary.color)
                    .accessibilityHidden(true)
                Text(presentation.expiryText)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            if mode.isBusy {
                Text(mode.busyText)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            confirmationButtons(presentation: presentation, isBusy: mode.isBusy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.identity)
    }

    private func exactActionList(_ actions: [AskHomeActionPresentation]) -> some View {
        Group {
            if usesScrollingList(forItemCount: actions.count) {
                ScrollView {
                    exactActionRows(actions)
                }
                .frame(maxHeight: AskHomeBarMetrics.actionListMaximumHeight)
            } else {
                exactActionRows(actions)
            }
        }
    }

    private func exactActionRows(_ actions: [AskHomeActionPresentation]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(actions) { action in
                actionRow(action)
                if action.id != actions.last?.id {
                    Divider()
                        .background(Theme.Colors.separator.color)
                        .padding(.vertical, Theme.Spacing.headerToContent)
                }
            }
        }
    }

    /// Keep one/two normal-size rows fully inline so the collapsed review
    /// surface stays compact. Accessibility text sizes and larger bounded
    /// backend proposals use a capped scrolling region instead of allowing
    /// the floating panel to grow without limit.
    private func usesScrollingList(forItemCount count: Int) -> Bool {
        sizeCategory.isAccessibilityCategory || count > 2
    }

    private func actionRow(_ action: AskHomeActionPresentation) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.headerToContent) {
                Text(action.commandSummary)
                    .font(.body)
                    .fontWeight(.medium)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                if action.isSensitive {
                    sensitiveBadge
                }
            }
            Text(action.targetSummary)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Theme.Spacing.headerToContent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(action.accessibilityLabel)
    }

    private var sensitiveBadge: some View {
        HStack(spacing: Theme.Spacing.headerToContent) {
            Image(systemName: SymbolCatalog.status.warningDegraded.activeName)
                .font(.footnote)
                .accessibilityHidden(true)
            Text("Sensitive")
                .font(.footnote)
                .fontWeight(.semibold)
        }
        .foregroundColor(Theme.StateColors.warning.color)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func confirmationButtons(presentation: AskHomeConfirmationPresentation, isBusy: Bool) -> some View {
        let count = presentation.actions.count
        let approveTitle = count == 1 ? "Approve 1 action" : "Approve \(count) actions"
        let approveAccessibility = presentation.includesSensitiveActions
            ? "\(approveTitle). Includes sensitive commands."
            : approveTitle

        return Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: Theme.Spacing.adjacentControlSeparation) {
                    approveButton(title: approveTitle, accessibilityLabel: approveAccessibility, isEnabled: !isBusy)
                    rejectButton(isEnabled: !isBusy)
                }
            } else {
                HStack(spacing: Theme.Spacing.adjacentControlSeparation) {
                    approveButton(title: approveTitle, accessibilityLabel: approveAccessibility, isEnabled: !isBusy)
                    rejectButton(isEnabled: !isBusy)
                }
            }
        }
    }

    private func approveButton(title: String, accessibilityLabel: String, isEnabled: Bool) -> some View {
        AskHomeBarActionButton(
            title: title,
            prominent: true,
            isEnabled: isEnabled,
            accessibilityLabel: accessibilityLabel,
            action: {
                _ = coordinator.approveCurrentConfirmation()
            }
        )
    }

    private func rejectButton(isEnabled: Bool) -> some View {
        AskHomeBarActionButton(
            title: "Reject proposal",
            prominent: false,
            isEnabled: isEnabled,
            accessibilityLabel: "Reject proposal. No commands will run.",
            action: {
                _ = coordinator.rejectCurrentConfirmation()
            }
        )
    }

    // MARK: Completion and failure panels

    private func completionPanel(_ completion: AskHomeCompletion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            HStack(alignment: .top, spacing: Theme.Spacing.tileInternalPadding) {
                Image(systemName: completion.kind == .rejected ? "xmark.circle.fill" : SymbolCatalog.status.readySuccess.activeName)
                    .font(.body)
                    .foregroundColor(completion.kind == .rejected ? Theme.Colors.textSecondary.color : Theme.StateColors.success.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                    Text(completion.title)
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($accessibilityFocus, equals: .outcomePanel)
                    Text(completion.detail)
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !completion.summary.isEmpty {
                Text(completion.summary)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !completion.results.isEmpty {
                resultList(completion.results)
            }

            actionRowGroup {
                if completion.remainingPendingConfirmationCount > 0 {
                    AskHomeBarActionButton(
                        title: completion.remainingPendingConfirmationCount == 1 ? "Review next proposal" : "Review next proposals",
                        prominent: true,
                        isEnabled: true,
                        accessibilityLabel: "Review next pending proposal",
                        action: {
                            _ = coordinator.reviewNextPendingConfirmation()
                        }
                    )
                }
                AskHomeBarActionButton(
                    title: "Dismiss",
                    prominent: false,
                    isEnabled: true,
                    accessibilityLabel: "Dismiss result",
                    action: coordinator.dismissOutcome
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.identity)
    }

    private func resultList(_ results: [AskHomeResultPresentation]) -> some View {
        Group {
            if usesScrollingList(forItemCount: results.count) {
                ScrollView {
                    resultRows(results)
                }
                .frame(maxHeight: AskHomeBarMetrics.actionListMaximumHeight)
            } else {
                resultRows(results)
            }
        }
    }

    private func resultRows(_ results: [AskHomeResultPresentation]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(results) { result in
                VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                    Text(result.statusText)
                        .font(.footnote)
                        .fontWeight(.semibold)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                    Text(result.commandSummary)
                        .font(.body)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                    if let target = result.targetName {
                        Text(result.roomName.map { "\(target), \($0)" } ?? target)
                            .font(.footnote)
                            .foregroundColor(Theme.Colors.textSecondary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, Theme.Spacing.headerToContent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)

                if result.id != results.last?.id {
                    Divider()
                        .background(Theme.Colors.separator.color)
                        .padding(.vertical, Theme.Spacing.headerToContent)
                }
            }
        }
    }

    private func failurePanel(_ failure: AskHomeFailure) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            HStack(alignment: .top, spacing: Theme.Spacing.tileInternalPadding) {
                Image(systemName: failure.kind == .expired ? SymbolCatalog.status.staleHistoryDelayed.activeName : SymbolCatalog.status.warningDegraded.activeName)
                    .font(.body)
                    .foregroundColor(failure.kind == .expired ? Theme.StateColors.warning.color : Theme.StateColors.critical.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                    Text(failure.title)
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($accessibilityFocus, equals: .outcomePanel)
                    Text(failure.message)
                        .font(.body)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            actionRowGroup {
                if failure.action == .retryPendingRestore {
                    AskHomeBarActionButton(
                        title: "Check pending proposals",
                        prominent: true,
                        isEnabled: true,
                        accessibilityLabel: "Check pending proposals again",
                        action: {
                            _ = coordinator.restorePendingConfirmations()
                        }
                    )
                }
                if failure.action == .openActivity, let onShowActivity {
                    AskHomeBarActionButton(
                        title: "Open activity",
                        prominent: true,
                        isEnabled: true,
                        accessibilityLabel: "Open activity history",
                        action: onShowActivity
                    )
                }
                AskHomeBarActionButton(
                    title: "Dismiss",
                    prominent: false,
                    isEnabled: true,
                    accessibilityLabel: "Dismiss error",
                    action: coordinator.dismissOutcome
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.identity)
    }

    private func actionRowGroup<Actions: View>(@ViewBuilder actions: () -> Actions) -> some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: Theme.Spacing.adjacentControlSeparation) {
                    actions()
                }
            } else {
                HStack(spacing: Theme.Spacing.adjacentControlSeparation) {
                    actions()
                }
            }
        }
    }

    // MARK: - Assistive phase transitions

    private func handleAccessibilityPhaseChange(_ phase: AskHomePhase) {
        if let announcement = AskHomeAccessibility.announcementText(for: phase) {
            // Announce only busy/progress transitions. Structural confirmation
            // and outcome transitions move focus instead, avoiding duplicate
            // speech for the same state change.
            DispatchQueue.main.async {
                UIAccessibility.post(notification: .announcement, argument: announcement)
            }
        }

        guard AskHomeAccessibility.shouldMoveFocus(for: phase),
              let focusPart = AskHomeAccessibility.focusPart(for: phase) else { return }

        // The destination heading is inserted by this same view update. Defer
        // one runloop turn so SwiftUI can materialize it. Resetting an equal
        // stale value makes a second outcome/confirmation focusable even when
        // it uses the same coarse panel identity as the previous one.
        if accessibilityFocus == focusPart {
            accessibilityFocus = nil
        }
        DispatchQueue.main.async {
            accessibilityFocus = focusPart
        }
    }

    // MARK: - Surface and motion policy

    private var hasExpandedContent: Bool {
        switch coordinator.phase {
        case .idle: return false
        case .proposing, .confirmationRequired, .approving, .rejecting, .completed, .failed: return true
        }
    }

    private var barShape: RoundedRectangle {
        RoundedRectangle(
            cornerRadius: hasExpandedContent ? Theme.Radius.detail : Theme.Radius.pillSlider,
            style: .continuous
        )
    }

    @ViewBuilder private var barBackground: some View {
        if reduceTransparency || increaseContrast {
            barShape.fill(Theme.Colors.surface.color)
        } else {
            // `regularMaterial` is the least translucent approved persistent
            // material choice for this floating bar; there is exactly one
            // material layer and no nested material.
            barShape.fill(.regularMaterial)
        }
    }

    private var barBorder: some View {
        barShape.stroke(
            increaseContrast
                ? Theme.Colors.tileOffBorderFullStrength.color
                : Theme.Colors.separator.color,
            lineWidth: increaseContrast ? Theme.Border.increaseContrastWidth : Theme.Border.hairlineWidth
        )
    }

    // State changes are intentionally instant. That is fully usable with
    // Reduce Motion because no custom displacement/scale or fade is required
    // to understand progress or confirmation state.
}

/// Explicit rectangular 44 pt control used by the command bar. Text remains
/// the accessible name; no icon-only meaning is hidden from VoiceOver.
private struct AskHomeBarActionButton: View {
    let title: String
    let prominent: Bool
    let isEnabled: Bool
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: Theme.HitTarget.minimum, minHeight: Theme.HitTarget.minimum)
                .padding(.horizontal, Theme.Spacing.controlRow)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        .fill(prominent ? Theme.Colors.textPrimary.color : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        .stroke(
                            prominent ? Color.clear : Theme.Colors.textSecondary.color,
                            lineWidth: Theme.Border.hairlineWidth
                        )
                )
                .foregroundColor(prominent ? Theme.Colors.surface.color : Theme.Colors.textPrimary.color)
        }
        .buttonStyle(.shellActionFeedback(prominent: prominent))
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.55)
        .accessibilityLabel(accessibilityLabel)
    }
}
