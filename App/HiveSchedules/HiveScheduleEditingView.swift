import SwiftUI
import HomeCore


struct HiveScheduleEditingView: View {
    @ObservedObject var coordinator: HiveScheduleEditorCoordinator
    let compactLayout: Bool

    @State private var showsDiscardConfirmation = false

    private var draftPresentation: HiveScheduleDraftPresentation? {
        coordinator.state.draftPresentation
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                Text("Edit draft")
                    .font(.title3)
                    .fontWeight(.semibold)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .accessibilityAddTraits(.isHeader)
                Text("Nothing changes in Hive while you edit. Review the complete seven-day replacement, then confirm it explicitly.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !coordinator.state.validationIssues.isEmpty {
                HiveScheduleValidationIssuesView(issues: coordinator.state.validationIssues)
            }

            if let draftPresentation {
                HiveScheduleDaySelector(
                    days: draftPresentation.days,
                    selectedDay: coordinator.state.selectedDay,
                    compactLayout: compactLayout,
                    select: { coordinator.selectDay($0) }
                )

                HiveScheduleEditingActions(
                    coordinator: coordinator,
                    selectedDayTitle: draftPresentation.day(coordinator.state.selectedDay)?.title ?? coordinator.state.selectedDay.rawValue.capitalized
                )

                if let selected = draftPresentation.day(coordinator.state.selectedDay) {
                    HiveScheduleSelectedDayEditor(
                        coordinator: coordinator,
                        day: selected,
                        compactLayout: compactLayout
                    )
                }
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                Button {
                    _ = coordinator.reviewReplacement()
                } label: {
                    DeviceDetailButtonLabel("Review complete replacement", systemName: SymbolCatalog.status.information.activeName)
                }
                .buttonStyle(.homeosDetail(.primary))
                .disabled(!canReview)
                .accessibilityIdentifier("hiveSchedule.review")

                Button {
                    showsDiscardConfirmation = true
                } label: {
                    DeviceDetailButtonLabel("Discard changes", systemName: nil)
                }
                .buttonStyle(.homeosDetail(.destructive))
                .disabled(!coordinator.state.isDirty || coordinator.state.isSaving)
                .accessibilityIdentifier("hiveSchedule.discard")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hiveSchedule.editing")
        .alert(isPresented: $showsDiscardConfirmation) {
            let message: String
            if case .failed(let failure) = coordinator.state.saveState {
                message = "This restores the editable draft to the week most recently confirmed by HOMEos. \(failure.writeOutcomeCopy) Discarding this draft is local only and does not undo or change Hive."
            } else {
                message = "This restores the editable draft to the week most recently confirmed by HOMEos. Discarding is local only and does not change Hive."
            }
            return Alert(
                title: Text("Discard draft schedule changes?"),
                message: Text(message),
                primaryButton: .destructive(Text("Discard changes")) {
                    coordinator.discardDraftChanges()
                },
                secondaryButton: .cancel(Text("Keep editing"))
            )
        }
    }

    private var canReview: Bool {
        coordinator.state.isDirty
            && coordinator.state.validationIssues.isEmpty
            && !coordinator.state.isSaving
    }
}

private struct HiveScheduleValidationIssuesView: View {
    let issues: [HiveScheduleValidationIssuePresentation]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            Label("Fix these schedule problems before review", systemImage: SymbolCatalog.status.warningDegraded.activeName)
                .font(.headline)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            ForEach(issues) { issue in
                Text(issue.message)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.Spacing.tileInternalPadding)
        .hiveScheduleGroupedBorder(color: Theme.StateColors.warning.color)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hiveSchedule.validationIssues")
    }
}

private struct HiveScheduleDaySelector: View {
    let days: [HiveScheduleEditableDayPresentation]
    let selectedDay: HiveScheduleDay
    let compactLayout: Bool
    let select: (HiveScheduleDay) -> Void

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increaseContrast: Bool {
        DeviceDetailAccessibility.isIncreasedContrast(colorSchemeContrast)
    }

    private var columns: [GridItem] {
        compactLayout
            ? [GridItem(.flexible(), spacing: Theme.Spacing.headerToContent)]
            : [GridItem(.adaptive(minimum: 112), spacing: Theme.Spacing.headerToContent)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text("Choose a day")
                .font(.headline)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: Theme.Spacing.headerToContent) {
                ForEach(days) { day in
                    Button {
                        select(day.day)
                    } label: {
                        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                            HStack(spacing: Theme.Spacing.headerToContent / 2) {
                                if day.day == selectedDay {
                                    Image(systemName: SymbolCatalog.status.readySuccess.activeName)
                                        .accessibilityHidden(true)
                                }
                                Text(day.shortTitle)
                                    .font(.headline)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text(day.day == selectedDay ? "Selected · \(day.slotCountText)" : day.slotCountText)
                                .font(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .padding(Theme.Spacing.headerToContent)
                        .frame(maxWidth: .infinity, minHeight: Theme.HitTarget.minimum, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                .fill(day.day == selectedDay ? Theme.Colors.tileOffPressedFallback.color : Theme.Colors.tileOffFallback.color)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                .strokeBorder(
                                    day.day == selectedDay
                                        ? Theme.Colors.textSecondary.color
                                        : (increaseContrast ? Theme.Colors.tileOffBorderFullStrength.color : Theme.Colors.separator.color),
                                    lineWidth: day.day == selectedDay || increaseContrast ? Theme.Border.increaseContrastWidth : Theme.Border.hairlineWidth
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Edit \(day.title)"))
                    .accessibilityValue(Text(day.day == selectedDay ? "Selected, \(day.slotCountText)" : day.slotCountText))
                    .accessibilityIdentifier("hiveSchedule.daySelect.\(day.day.rawValue)")
                }
            }
        }
    }
}

private struct HiveScheduleEditingActions: View {
    @ObservedObject var coordinator: HiveScheduleEditorCoordinator
    let selectedDayTitle: String

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increaseContrast: Bool {
        DeviceDetailAccessibility.isIncreasedContrast(colorSchemeContrast)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            Button {
                coordinator.addSlot(day: coordinator.state.selectedDay)
            } label: {
                DeviceDetailButtonLabel("Add slot to \(selectedDayTitle)", systemName: SymbolCatalog.status.add.activeName)
            }
            .buttonStyle(.homeosDetail(.normal))
            .disabled(!canAdd || coordinator.state.isSaving)
            .accessibilityIdentifier("hiveSchedule.addSlot.\(coordinator.state.selectedDay.rawValue)")

            Menu {
                ForEach(HiveScheduleDay.allCases.filter { $0 != coordinator.state.selectedDay }, id: \.self) { source in
                    Button("Copy \(dayTitle(source))") {
                        coordinator.copyDay(source: source, target: coordinator.state.selectedDay)
                    }
                }
            } label: {
                DeviceDetailButtonLabel("Copy another day into \(selectedDayTitle)", systemName: nil)
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .padding(.horizontal, Theme.Spacing.controlRow)
                    .frame(minHeight: Theme.HitTarget.minimum)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                            .fill(Theme.Colors.tileOffFallback.color)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                            .strokeBorder(
                                increaseContrast ? Theme.Colors.tileOffBorderFullStrength.color : Theme.Colors.separator.color,
                                lineWidth: increaseContrast ? Theme.Border.increaseContrastWidth : Theme.Border.hairlineWidth
                            )
                    )
            }
            .disabled(coordinator.state.isSaving)
            .accessibilityIdentifier("hiveSchedule.copyDayMenu")

            Text("Copying replaces only the draft slots for \(selectedDayTitle). Nothing is sent to Hive until the whole week is reviewed and confirmed.")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var canAdd: Bool {
        guard let draft = coordinator.state.draft else { return false }
        return HiveScheduleEditingReducer.canAddSlot(to: draft, day: coordinator.state.selectedDay)
    }

    private func dayTitle(_ day: HiveScheduleDay) -> String {
        coordinator.state.draftPresentation?.day(day)?.title ?? day.rawValue.capitalized
    }
}

private struct HiveScheduleSelectedDayEditor: View {
    @ObservedObject var coordinator: HiveScheduleEditorCoordinator
    let day: HiveScheduleEditableDayPresentation
    let compactLayout: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.controlRow) {
                Text(day.title)
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text(day.slotCountText)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            }

            if day.slots.isEmpty {
                Text("No slots in this draft day. Add at least one slot before review; leaving a day empty is invalid.")
                    .font(.body)
                    .foregroundColor(Theme.StateColors.warning.color)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(day.slots) { slot in
                    HiveScheduleSlotEditorRow(
                        coordinator: coordinator,
                        day: day.day,
                        dayTitle: day.title,
                        slot: slot,
                        compactLayout: compactLayout
                    )
                }
            }
        }
        .padding(Theme.Spacing.tileInternalPadding)
        .hiveScheduleGroupedBorder()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hiveSchedule.editDay.\(day.day.rawValue)")
    }
}

private struct HiveScheduleSlotEditorRow: View {
    @ObservedObject var coordinator: HiveScheduleEditorCoordinator
    let day: HiveScheduleDay
    let dayTitle: String
    let slot: HiveScheduleEditableSlotPresentation
    let compactLayout: Bool

    var body: some View {
        Group {
            if compactLayout {
                VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                    timeControl
                    valueControl
                    removeButton(expanded: true)
                }
            } else {
                HStack(alignment: .center, spacing: Theme.Spacing.controlRow) {
                    timeControl
                    valueControl
                    Spacer(minLength: Theme.Spacing.controlRow)
                    removeButton(expanded: false)
                }
            }
        }
        .padding(Theme.Spacing.headerToContent)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .fill(Theme.Colors.tileOffFallback.color)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hiveSchedule.slot.\(day.rawValue).\(slot.slotID.uuidString)")
    }

    private var timeControl: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
            Text("Start")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
            DatePicker(
                "Start time",
                selection: Binding(
                    get: { slot.timeEditDate },
                    set: { date in
                        coordinator.updateStartMinute(
                            day: day,
                            slotID: slot.slotID,
                            minute: HiveScheduleEditingReducer.minute(
                                from: date,
                                timeZoneIdentifier: coordinator.state.draft?.timeZoneIdentifier ?? "UTC"
                            )
                        )
                    }
                ),
                displayedComponents: .hourAndMinute
            )
            .environment(\.timeZone, coordinator.state.draftPresentation?.timeZone ?? .current)
            .datePickerStyle(CompactDatePickerStyle())
            .labelsHidden()
            .frame(minHeight: Theme.HitTarget.minimum)
            .contentShape(Rectangle())
            .disabled(coordinator.state.isSaving)
            .accessibilityLabel(Text("\(dayTitle) slot start time"))
            .accessibilityValue(Text(slot.timeText))
            .accessibilityIdentifier("hiveSchedule.slotTime.\(day.rawValue).\(slot.slotID.uuidString)")
        }
    }

    @ViewBuilder
    private var valueControl: some View {
        if coordinator.state.kind == .heating, slot.heatingTargetCelsius != nil {
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                Text("Target")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                HStack(spacing: Theme.Spacing.headerToContent) {
                    adjustmentButton(systemName: DeviceDetailEndpointSymbols.decrease, label: "Decrease \(dayTitle) \(slot.timeText) target") {
                        coordinator.updateHeatingTarget(day: day, slotID: slot.slotID, delta: -0.5)
                    }
                    Text(slot.valueText)
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .frame(minWidth: Theme.HitTarget.minimum * 1.5)
                    adjustmentButton(systemName: DeviceDetailEndpointSymbols.increase, label: "Increase \(dayTitle) \(slot.timeText) target") {
                        coordinator.updateHeatingTarget(day: day, slotID: slot.slotID, delta: 0.5)
                    }
                }
                .accessibilityElement(children: .contain)
            }
        } else if let isOn = slot.hotWaterIsOn {
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                Text("Hot water")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                Toggle(isOn: Binding(
                    get: { isOn },
                    set: { coordinator.updateHotWaterValue(day: day, slotID: slot.slotID, isOn: $0) }
                )) {
                    Text(isOn ? "On" : "Off")
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                }
                .toggleStyle(.switch)
                .frame(minHeight: Theme.HitTarget.minimum)
                .contentShape(Rectangle())
                .disabled(coordinator.state.isSaving)
                .accessibilityLabel(Text("\(dayTitle) hot water at \(slot.timeText)"))
                .accessibilityIdentifier("hiveSchedule.slotHotWater.\(day.rawValue).\(slot.slotID.uuidString)")
            }
        }
    }

    private func adjustmentButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .frame(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum)
        }
        .buttonStyle(.homeosDetail(.normal))
        .disabled(coordinator.state.isSaving)
        .accessibilityLabel(Text(label))
    }

    private func removeButton(expanded: Bool) -> some View {
        Button {
            coordinator.removeSlot(day: day, slotID: slot.slotID)
        } label: {
            Text("Remove")
                .font(.headline)
                .foregroundColor(Theme.StateColors.critical.color)
                .frame(maxWidth: expanded ? .infinity : nil, minHeight: Theme.HitTarget.minimum)
        }
        .buttonStyle(.homeosDetail(.destructive))
        .disabled(coordinator.state.isSaving)
        .accessibilityLabel(Text("Remove \(dayTitle) slot at \(slot.timeText)"))
        .accessibilityIdentifier("hiveSchedule.removeSlot.\(day.rawValue).\(slot.slotID.uuidString)")
    }
}
