import SwiftUI
import HomeAppCore
import HomeCore

/// Shared shell for the three automation sections. Views receive only the
/// precomputed view state and emit intents; loading/error/empty copy is
/// honest about the on-demand read rather than pretending automation rules
/// are continuously polled device state.
struct DeviceAutomationSectionContent: View {
    let kind: CapabilityKind
    let automation: DeviceAutomationViewState
    /// Composition-time clock input, matching the detail component contract:
    /// no per-control timers. Countdown remaining time is derived statically
    /// from this instant, which is exactly as honest as the on-demand read it
    /// comes from — a ticking display would falsely imply live polling.
    var now: Date = Date()
    let onIntent: (DeviceAutomationIntent) -> Void

    var body: some View {
        switch automation.loadState {
        case .loading:
            PendingCommandLabel(copy: "Reading \(nounPlural) from the device…")
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
        case .failed(let copy):
            VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                Text(copy)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    onIntent(.refresh)
                } label: {
                    DeviceDetailButtonLabel("Try again", systemName: SymbolCatalog.status.refresh.activeName)
                }
                .buttonStyle(.homeosDetail(.normal))
                .accessibilityIdentifier("automation.\(kind.rawValue).retry")
            }
        case .loaded(let snapshot, let loadedAt):
            loadedContent(snapshot: snapshot, loadedAt: loadedAt)
        }

        if let errorCopy = automation.operationErrorCopy {
            Text(errorCopy)
                .font(.footnote)
                .foregroundColor(Theme.StateColors.warning.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func loadedContent(snapshot: DeviceAutomationSnapshot, loadedAt: Date) -> some View {
        switch kind {
        case .deviceSchedule:
            if let schedule = snapshot.schedule {
                ScheduleRuleListContent(
                    list: schedule,
                    isPerformingOperation: automation.isPerformingOperation,
                    onIntent: onIntent
                )
            }
        case .countdownTimer:
            if let countdown = snapshot.countdown {
                CountdownTimerContent(
                    list: countdown,
                    loadedAt: loadedAt,
                    now: now,
                    isPerformingOperation: automation.isPerformingOperation,
                    onIntent: onIntent
                )
            }
        case .awayMode:
            if let awayMode = snapshot.awayMode {
                AwayModeRuleListContent(
                    list: awayMode,
                    isPerformingOperation: automation.isPerformingOperation,
                    onIntent: onIntent
                )
            }
        default:
            EmptyView()
        }
    }

    private var nounPlural: String {
        switch kind {
        case .deviceSchedule: return "schedules"
        case .countdownTimer: return "timers"
        case .awayMode: return "away-mode rules"
        default: return "automation rules"
        }
    }
}

// MARK: - Schedule

struct ScheduleRuleListContent: View {
    let list: DeviceScheduleRuleList
    let isPerformingOperation: Bool
    let onIntent: (DeviceAutomationIntent) -> Void

    @State private var editedDraft: ScheduleRuleDraft?
    @State private var isPresentingEditor = false
    @State private var rulePendingDeletion: AutomationScheduleRowPresentation?

    private var rows: [AutomationScheduleRowPresentation] {
        DeviceAutomationPresentationFactory.scheduleRows(list)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if list.isEnabled == false {
                VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                    Text("All schedules are switched off on this device. Individual rules won’t run.")
                        .font(.footnote)
                        .foregroundColor(Theme.StateColors.warning.color)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        onIntent(.setScheduleMasterEnabled(true))
                    } label: {
                        DeviceDetailButtonLabel("Switch all schedules on", systemName: nil)
                    }
                    .buttonStyle(.homeosDetail(.normal))
                    .disabled(isPerformingOperation)
                }
            }
            if rows.isEmpty {
                Text("No schedules. This device runs no timed actions.")
                    .font(.body)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(rows) { row in
                    AutomationRuleRow(
                        primaryText: row.timeText,
                        secondaryText: "\(row.repeatText) · \(row.actionText)",
                        isEnabled: row.isEnabled,
                        isPerformingOperation: isPerformingOperation,
                        accessibilityEditHint: "Edit schedule",
                        toggleAccessibilityIdentifier: "automation.schedule.toggle.\(row.id)",
                        onToggle: { isEnabled in
                            guard let id = row.rule.id else { return }
                            onIntent(.setScheduleRuleEnabled(id: id, isEnabled: isEnabled))
                        },
                        onEdit: row.canEdit ? {
                            if let draft = ScheduleRuleDraft(rule: row.rule) {
                                editedDraft = draft
                                isPresentingEditor = true
                            }
                        } : nil,
                        onDelete: row.rule.id == nil ? nil : {
                            rulePendingDeletion = row
                        }
                    )
                }
            }
            Button {
                editedDraft = ScheduleRuleDraft()
                isPresentingEditor = true
            } label: {
                DeviceDetailButtonLabel("Add schedule", systemName: DeviceDetailEndpointSymbols.increase)
            }
            .buttonStyle(.homeosDetail(.normal))
            .disabled(isPerformingOperation)
            .accessibilityIdentifier("automation.schedule.add")
        }
        .sheet(isPresented: $isPresentingEditor) {
            if let draft = editedDraft {
                ScheduleRuleEditorView(
                    draft: draft,
                    onSave: { rule in
                        isPresentingEditor = false
                        onIntent(.saveScheduleRule(rule))
                    },
                    onCancel: {
                        isPresentingEditor = false
                    }
                )
            }
        }
        .alert(item: $rulePendingDeletion) { row in
            Alert(
                title: Text("Delete this schedule?"),
                message: Text("\(row.timeText), \(row.repeatText.lowercased()) · \(row.actionText.lowercased()). This change is written to the device straight away."),
                primaryButton: .destructive(Text("Delete")) {
                    if let id = row.rule.id {
                        onIntent(.removeScheduleRule(id: id))
                    }
                },
                secondaryButton: .cancel()
            )
        }
    }
}

// MARK: - Countdown timer

struct CountdownTimerContent: View {
    let list: DeviceCountdownRuleList
    let loadedAt: Date
    let now: Date
    let isPerformingOperation: Bool
    let onIntent: (DeviceAutomationIntent) -> Void

    @State private var isPresentingEditor = false

    private var rows: [AutomationCountdownRowPresentation] {
        DeviceAutomationPresentationFactory.countdownRows(list)
    }

    private var activeRow: AutomationCountdownRowPresentation? {
        rows.first(where: { $0.rule.isEnabled })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if let row = activeRow {
                let remaining = DeviceAutomationFormatting.countdownRemainingSeconds(
                    remainingSecondsAtLoad: row.remainingSecondsAtLoad,
                    loadedAt: loadedAt,
                    now: now
                )
                VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                    Text(row.actionText == "Turn on" ? "Turns on in \(DeviceAutomationFormatting.durationText(seconds: remaining))" : "Turns off in \(DeviceAutomationFormatting.durationText(seconds: remaining))")
                        .font(.body)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                    if remaining == 0 {
                        Text("The timer should have finished. Refresh to confirm the device state.")
                            .font(.footnote)
                            .foregroundColor(Theme.Colors.textSecondary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Set for \(row.delayText). Derived from when the rules were read, not live-polled; refresh to update.")
                            .font(.footnote)
                            .foregroundColor(Theme.Colors.textSecondary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: Theme.Spacing.adjacentControlSeparation) {
                    Button {
                        if let id = row.rule.id {
                            onIntent(.cancelCountdownTimer(id: id))
                        }
                    } label: {
                        DeviceDetailButtonLabel("Cancel timer", systemName: nil)
                    }
                    .buttonStyle(.homeosDetail(.normal))
                    .disabled(isPerformingOperation)
                    .accessibilityIdentifier("automation.timer.cancel")
                    Button {
                        onIntent(.refresh)
                    } label: {
                        DeviceDetailButtonLabel("Refresh", systemName: SymbolCatalog.status.refresh.activeName)
                    }
                    .buttonStyle(.homeosDetail(.normal))
                    .disabled(isPerformingOperation)
                    .accessibilityIdentifier("automation.timer.refresh")
                }
            } else {
                Text("No active timer.")
                    .font(.body)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            }
            Button {
                isPresentingEditor = true
            } label: {
                DeviceDetailButtonLabel(activeRow == nil ? "Set timer" : "Replace timer", systemName: DeviceDetailEndpointSymbols.increase)
            }
            .buttonStyle(.homeosDetail(.normal))
            .disabled(isPerformingOperation)
            .accessibilityIdentifier("automation.timer.set")
        }
        .sheet(isPresented: $isPresentingEditor) {
            CountdownTimerEditorView(
                replacesActiveTimer: activeRow != nil,
                onSave: { draft in
                    isPresentingEditor = false
                    onIntent(.replaceCountdownTimer(delaySeconds: draft.delaySeconds, turnOn: draft.turnOn))
                },
                onCancel: {
                    isPresentingEditor = false
                }
            )
        }
    }
}

// MARK: - Away mode

struct AwayModeRuleListContent: View {
    let list: DeviceAwayModeRuleList
    let isPerformingOperation: Bool
    let onIntent: (DeviceAutomationIntent) -> Void

    @State private var editedDraft: AwayModeRuleDraft?
    @State private var isPresentingEditor = false
    @State private var rulePendingDeletion: AutomationAwayModeRowPresentation?

    private var rows: [AutomationAwayModeRowPresentation] {
        DeviceAutomationPresentationFactory.awayModeRows(list)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if list.isEnabled == false {
                VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                    Text("Away mode is switched off on this device.")
                        .font(.footnote)
                        .foregroundColor(Theme.StateColors.warning.color)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        onIntent(.setAwayModeMasterEnabled(true))
                    } label: {
                        DeviceDetailButtonLabel("Switch away mode on", systemName: nil)
                    }
                    .buttonStyle(.homeosDetail(.normal))
                    .disabled(isPerformingOperation)
                }
            }
            if rows.isEmpty {
                Text("No away-mode windows. The device won’t simulate presence.")
                    .font(.body)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(rows) { row in
                    AutomationRuleRow(
                        primaryText: row.windowText,
                        secondaryText: row.repeatText,
                        isEnabled: row.isEnabled,
                        isPerformingOperation: isPerformingOperation,
                        accessibilityEditHint: "Edit away-mode window",
                        toggleAccessibilityIdentifier: "automation.awayMode.toggle.\(row.id)",
                        onToggle: { isEnabled in
                            guard let id = row.rule.id else { return }
                            onIntent(.setAwayModeRuleEnabled(id: id, isEnabled: isEnabled))
                        },
                        onEdit: row.canEdit ? {
                            if let draft = AwayModeRuleDraft(rule: row.rule) {
                                editedDraft = draft
                                isPresentingEditor = true
                            }
                        } : nil,
                        onDelete: row.rule.id == nil ? nil : {
                            rulePendingDeletion = row
                        }
                    )
                }
            }
            Button {
                editedDraft = AwayModeRuleDraft()
                isPresentingEditor = true
            } label: {
                DeviceDetailButtonLabel("Add away-mode window", systemName: DeviceDetailEndpointSymbols.increase)
            }
            .buttonStyle(.homeosDetail(.normal))
            .disabled(isPerformingOperation)
            .accessibilityIdentifier("automation.awayMode.add")
        }
        .sheet(isPresented: $isPresentingEditor) {
            if let draft = editedDraft {
                AwayModeRuleEditorView(
                    draft: draft,
                    onSave: { rule in
                        isPresentingEditor = false
                        onIntent(.saveAwayModeRule(rule))
                    },
                    onCancel: {
                        isPresentingEditor = false
                    }
                )
            }
        }
        .alert(item: $rulePendingDeletion) { row in
            Alert(
                title: Text("Delete this away-mode window?"),
                message: Text("\(row.windowText), \(row.repeatText.lowercased()). This change is written to the device straight away."),
                primaryButton: .destructive(Text("Delete")) {
                    if let id = row.rule.id {
                        onIntent(.removeAwayModeRule(id: id))
                    }
                },
                secondaryButton: .cancel()
            )
        }
    }
}

// MARK: - Shared rule row

/// One automation rule row: edit affordance on the left, enable toggle on the
/// right, delete as an explicit small destructive button. The toggle and the
/// edit/delete buttons are sibling accessibility elements rather than nested
/// hit regions.
struct AutomationRuleRow: View {
    let primaryText: String
    let secondaryText: String
    let isEnabled: Bool
    let isPerformingOperation: Bool
    let accessibilityEditHint: String
    var toggleAccessibilityIdentifier: String? = nil
    let onToggle: (Bool) -> Void
    let onEdit: (() -> Void)?
    let onDelete: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.controlRow) {
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                Text(primaryText)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                Text(secondaryText)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Theme.Spacing.controlRow)
            if let onEdit {
                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .font(.body)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .frame(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum)
                }
                .buttonStyle(.plain)
                .disabled(isPerformingOperation)
                .accessibilityLabel(Text(accessibilityEditHint))
            }
            if let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.body)
                        .foregroundColor(Theme.StateColors.critical.color)
                        .frame(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum)
                }
                .buttonStyle(.plain)
                .disabled(isPerformingOperation)
                .accessibilityLabel(Text("Delete"))
            }
            Toggle(isOn: Binding(
                get: { isEnabled },
                set: { onToggle($0) }
            )) {
                Text("Enabled")
            }
            .labelsHidden()
            .disabled(isPerformingOperation)
            .accessibilityLabel(Text("\(primaryText), \(secondaryText) enabled"))
            .accessibilityIdentifier(toggleAccessibilityIdentifier ?? "automation.rule.toggle")
        }
        .accessibilityElement(children: .contain)
    }
}
