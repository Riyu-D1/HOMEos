import SwiftUI

/// Identity wrapper for the single detail-root automation editor
/// presentation. iPadOS 15 cannot render sheet content whose `.sheet`
/// modifier is attached deep inside the detail ScrollView: the nested
/// presentation window appears but the content tree is never populated
/// (reproduced in the UI test failure recording as a blank white sheet).
/// Editor presentation is therefore hoisted to the detail root, outside
/// the scroll content; sections only request a draft be presented.
struct AutomationEditorDraft: Identifiable {
    enum Kind {
        case schedule(ScheduleRuleDraft)
        case countdown(replacesActiveTimer: Bool)
        case awayMode(AwayModeRuleDraft)
    }

    let id = UUID()
    let kind: Kind
}

/// Identity wrapper for the hoisted destructive-action confirmation. The
/// alert must live beside the detail-root sheet for the same reason as the
/// editors: iPadOS 15 does not reliably present nested confirmation alerts
/// whose modifier is attached inside the scrolled detail content — the tap
/// lands on the row and nothing ever appears.
struct AutomationDeletionRequest: Identifiable {
    enum Kind {
        case scheduleRule(id: String)
        case awayModeRule(id: String)
    }

    let id = UUID()
    let kind: Kind
    let title: String
    let message: String
}

import HomeAppCore
import HomeCore

/// Shared time-of-day editor used by the schedule and away-mode editors. It
/// edits raw draft fields rather than owning a copy, so the parent editor's
/// draft remains the single mutable value.
struct AutomationTimeEditor: View {
    let label: String
    @Binding var timeKind: ScheduleRuleDraft.TimeKind
    @Binding var hour: Int
    @Binding var minute: Int
    @Binding var solarOffsetMinutes: Int

    private var clockDate: Binding<Date> {
        Binding(
            get: {
                var components = DateComponents()
                components.year = 2000
                components.month = 1
                components.day = 1
                components.hour = hour
                components.minute = minute
                return Calendar(identifier: .gregorian).date(from: components) ?? Date(timeIntervalSince1970: 0)
            },
            set: { newValue in
                let components = Calendar(identifier: .gregorian).dateComponents([.hour, .minute], from: newValue)
                hour = components.hour ?? hour
                minute = components.minute ?? minute
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            Text(label)
                .font(.headline)
                .foregroundColor(Theme.Colors.textPrimary.color)
            Picker(label, selection: $timeKind) {
                Text("Time of day").tag(ScheduleRuleDraft.TimeKind.clock)
                Text("Sunrise").tag(ScheduleRuleDraft.TimeKind.sunrise)
                Text("Sunset").tag(ScheduleRuleDraft.TimeKind.sunset)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("automation.editor.timeKind.\(label)")

            if timeKind == .clock {
                DatePicker(
                    label,
                    selection: clockDate,
                    displayedComponents: .hourAndMinute
                )
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("automation.editor.clock.\(label)")
            } else {
                Stepper(value: $solarOffsetMinutes, in: -DeviceAutomationTime.maximumSolarOffsetMinutes...DeviceAutomationTime.maximumSolarOffsetMinutes, step: 5) {
                    Text(offsetCopy)
                        .font(.body)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("automation.editor.offset.\(label)")
                Text("The device uses its own location for \(timeKind == .sunrise ? "sunrise" : "sunset") times.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var offsetCopy: String {
        DeviceAutomationFormatting.solarText(
            event: timeKind == .sunrise ? "sunrise" : "sunset",
            offsetMinutes: solarOffsetMinutes
        )
    }
}

/// Sunday-first weekday chip selector. An empty selection means a one-shot
/// rule; the hint states that honestly instead of hiding it.
struct AutomationWeekdaySelector: View {
    @Binding var selection: WeekdaySet

    private let days: [(WeekdaySet, Int)] = [
        (.sunday, 0), (.monday, 1), (.tuesday, 2), (.wednesday, 3),
        (.thursday, 4), (.friday, 5), (.saturday, 6)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text("Repeat")
                .font(.headline)
                .foregroundColor(Theme.Colors.textPrimary.color)
            HStack(spacing: Theme.Spacing.headerToContent) {
                ForEach(days, id: \.1) { day, index in
                    let isSelected = selection.contains(day)
                    Button {
                        selection = isSelected
                            ? WeekdaySet(bits: selection.bits & ~day.bits)
                            : selection.union(day)
                    } label: {
                        Text(shortLabel(index: index))
                            .font(.callout)
                            .fontWeight(isSelected ? .semibold : .regular)
                            .foregroundColor(isSelected ? Theme.Colors.textPrimary.color : Theme.Colors.textSecondary.color)
                            .frame(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum)
                            .background(
                                Circle()
                                    .fill(isSelected ? Theme.Colors.tileOffPressedFallback.color : Theme.Colors.tileOffFallback.color)
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(fullLabel(index: index)))
                    .accessibilityValue(Text(isSelected ? "Selected" : "Not selected"))
                    .accessibilityIdentifier("automation.editor.day.\(index)")
                }
            }
            Text(selection.isEmpty ? "No days selected — runs once." : DeviceAutomationFormatting.repeatText(selection))
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func shortLabel(index: Int) -> String {
        let symbols = DeviceAutomationFormatting.shortWeekdaySymbols()
        guard index < symbols.count else { return "?" }
        return String(symbols[index].prefix(1))
    }

    private func fullLabel(index: Int) -> String {
        let symbols = Calendar(identifier: .gregorian).weekdaySymbols
        guard index < symbols.count else { return "Day" }
        return symbols[index]
    }
}

/// Shared editor chrome: Cancel/Save around a title. Save is the deliberate
/// write commitment; there is no additional confirmation because composing
/// the rule in this editor is itself the explicit user action. Deletion has
/// its own confirmation at the row.
struct AutomationEditorChrome<Content: View>: View {
    let title: String
    let saveEnabled: Bool
    let onSave: () -> Void
    let onCancel: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel", action: onCancel)
                    .buttonStyle(.shellSecondary)
                    .accessibilityIdentifier("automation.editor.cancel")
                Spacer(minLength: Theme.Spacing.controlRow)
                Text(title)
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                Spacer(minLength: Theme.Spacing.controlRow)
                Button("Save", action: onSave)
                    .buttonStyle(.shellSecondary)
                    .disabled(!saveEnabled)
                    .accessibilityIdentifier("automation.editor.save")
            }
            .padding(.horizontal, Theme.Detail.outerPadding)
            .padding(.vertical, Theme.Spacing.controlRow)

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                    content
                }
                .padding(Theme.Detail.outerPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(ImmediateScrollTouches())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Colors.surface.color.ignoresSafeArea())
    }
}

// MARK: - Schedule editor

struct ScheduleRuleEditorView: View {
    @State private var draft: ScheduleRuleDraft
    let onSave: (DeviceScheduleRule) -> Void
    let onCancel: () -> Void

    init(
        draft: ScheduleRuleDraft,
        onSave: @escaping (DeviceScheduleRule) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self._draft = State(initialValue: draft)
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        AutomationEditorChrome(
            title: draft.ruleID == nil ? "New schedule" : "Edit schedule",
            saveEnabled: true,
            onSave: save,
            onCancel: onCancel
        ) {
            VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                Text("Action")
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                Picker("Action", selection: $draft.actionOn) {
                    Text("Turn on").tag(true)
                    Text("Turn off").tag(false)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("automation.editor.action")
                if !draft.extraDesiredStates.isEmpty {
                    Text("This rule also sets \(draft.extraDesiredStates.keys.sorted().map(DeviceAutomationFormatting.friendlyStateName).joined(separator: ", ")) from the Tapo app. Those settings are kept when you save.")
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            AutomationTimeEditor(
                label: "Time",
                timeKind: $draft.timeKind,
                hour: $draft.hour,
                minute: $draft.minute,
                solarOffsetMinutes: $draft.solarOffsetMinutes
            )

            AutomationWeekdaySelector(selection: $draft.repeatDays)

            Text("Schedules run on the device itself, even when this iPad is asleep.")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("automation.editor.schedule")
    }

    private func save() {
        guard let rule = try? draft.makeRule() else { return }
        onSave(rule)
    }
}

// MARK: - Away-mode editor

struct AwayModeRuleEditorView: View {
    @State private var draft: AwayModeRuleDraft
    let onSave: (DeviceAwayModeRule) -> Void
    let onCancel: () -> Void

    init(
        draft: AwayModeRuleDraft,
        onSave: @escaping (DeviceAwayModeRule) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self._draft = State(initialValue: draft)
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        AutomationEditorChrome(
            title: draft.ruleID == nil ? "New away-mode window" : "Edit away-mode window",
            saveEnabled: true,
            onSave: save,
            onCancel: onCancel
        ) {
            AutomationTimeEditor(
                label: "Starts",
                timeKind: $draft.startTimeKind,
                hour: $draft.startHour,
                minute: $draft.startMinute,
                solarOffsetMinutes: $draft.startSolarOffsetMinutes
            )

            AutomationTimeEditor(
                label: "Ends",
                timeKind: $draft.endTimeKind,
                hour: $draft.endHour,
                minute: $draft.endMinute,
                solarOffsetMinutes: $draft.endSolarOffsetMinutes
            )

            AutomationWeekdaySelector(selection: $draft.repeatDays)

            Text("During the window the device switches itself on and off at random so the home looks occupied.")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("automation.editor.awayMode")
    }

    private func save() {
        guard let rule = try? draft.makeRule() else { return }
        onSave(rule)
    }
}

// MARK: - Countdown timer editor

struct CountdownTimerEditorView: View {
    @State private var draft = CountdownTimerDraft()
    let replacesActiveTimer: Bool
    let onSave: (CountdownTimerDraft) -> Void
    let onCancel: () -> Void

    var body: some View {
        AutomationEditorChrome(
            title: "Set timer",
            saveEnabled: draft.isValid,
            onSave: { onSave(draft) },
            onCancel: onCancel
        ) {
            VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                Text("After")
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                HStack(spacing: Theme.Spacing.sectionSpacing) {
                    Stepper(value: $draft.hours, in: 0...24) {
                        Text("\(draft.hours) h")
                            .font(.body)
                            .foregroundColor(Theme.Colors.textPrimary.color)
                    }
                    .accessibilityIdentifier("automation.editor.timer.hours")
                    Stepper(value: $draft.minutes, in: 0...59, step: 5) {
                        Text("\(draft.minutes) min")
                            .font(.body)
                            .foregroundColor(Theme.Colors.textPrimary.color)
                    }
                    .accessibilityIdentifier("automation.editor.timer.minutes")
                }
                if draft.hours == 24, draft.minutes > 0 {
                    Text("Timers can run for at most 24 hours.")
                        .font(.footnote)
                        .foregroundColor(Theme.StateColors.warning.color)
                } else if !draft.isValid {
                    Text("Choose a duration longer than zero.")
                        .font(.footnote)
                        .foregroundColor(Theme.StateColors.warning.color)
                }
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                Text("Then")
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                Picker("Then", selection: $draft.turnOn) {
                    Text("Turn off").tag(false)
                    Text("Turn on").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("automation.editor.timer.action")
            }

            if replacesActiveTimer {
                Text("This replaces the timer currently active on the device. Devices support one timer at a time.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("automation.editor.timer")
    }
}
