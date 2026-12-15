import SwiftUI
import HomeCore


struct HiveScheduleReviewView: View {
    @ObservedObject var coordinator: HiveScheduleEditorCoordinator
    let requestConfirmation: (HiveScheduleReplacementConfirmation) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                Text("Review complete replacement")
                    .font(.title3)
                    .fontWeight(.semibold)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .accessibilityAddTraits(.isHeader)
                Text("Every slot from the last confirmed week and the proposed replacement is shown for all seven days. Replacement writes the reviewed week as a whole; there is no partial-day patch or hidden autosave.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let review = coordinator.state.reviewPresentation {
                HiveScheduleReviewSummaryView(review: review)
                ForEach(review.days) { day in
                    HiveScheduleReviewDayView(day: day)
                }
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                Button {
                    if let confirmation = coordinator.requestReplacementConfirmation() {
                        requestConfirmation(confirmation)
                    }
                } label: {
                    DeviceDetailButtonLabel("Replace schedule…", systemName: SymbolCatalog.status.warningDegraded.activeName)
                }
                .buttonStyle(.homeosDetail(.destructive))
                .disabled(coordinator.state.isSaving)
                .accessibilityIdentifier("hiveSchedule.replace")

                Button {
                    coordinator.returnToEditing()
                } label: {
                    DeviceDetailButtonLabel("Return to editing", systemName: nil)
                }
                .buttonStyle(.homeosDetail(.normal))
                .disabled(coordinator.state.isSaving)
                .accessibilityIdentifier("hiveSchedule.returnToEditing")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hiveSchedule.reviewing")
    }
}

private struct HiveScheduleReviewSummaryView: View {
    let review: HiveScheduleReviewPresentation

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text("Replacement summary")
                .font(.headline)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            Text("Confirmed \(review.summary.originalSlotCount) slots → replacement \(review.summary.replacementSlotCount) slots")
                .font(.body)
                .monospacedDigit()
                .foregroundColor(Theme.Colors.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
            Text(review.summary.changeCountSentenceText)
                .font(.callout)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
            Text(review.timeZoneCopy)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hiveSchedule.reviewSummary")
    }
}

private struct HiveScheduleReviewDayView: View {
    let day: HiveScheduleReviewDayPresentation

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            Text(day.title)
                .font(.headline)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            ForEach(day.rows) { row in
                VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.controlRow) {
                        Text(row.timeText)
                            .font(.body)
                            .monospacedDigit()
                            .foregroundColor(Theme.Colors.textPrimary.color)
                        Text(row.changeKind.title)
                            .font(.footnote)
                            .foregroundColor(changeColor(for: row.changeKind).color)
                        Spacer(minLength: 0)
                    }
                    switch row.changeKind {
                    case .unchanged:
                        Text("Stays \(row.replacementValueText ?? "unchanged")")
                            .font(.callout)
                            .foregroundColor(Theme.Colors.textPrimary.color)
                    case .valueChanged:
                        Text("Confirmed \(row.originalValueText ?? "unknown") → replacement \(row.replacementValueText ?? "unknown")")
                            .font(.callout)
                            .foregroundColor(Theme.Colors.textPrimary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    case .added:
                        Text("Added at \(row.replacementValueText ?? "the replacement value")")
                            .font(.callout)
                            .foregroundColor(Theme.Colors.textPrimary.color)
                    case .removed:
                        Text("Confirmed \(row.originalValueText ?? "value") is removed")
                            .font(.callout)
                            .foregroundColor(Theme.Colors.textPrimary.color)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("\(day.title) \(row.changeKind.title) slot"))
                .accessibilityValue(Text(row.accessibilityText))
            }
        }
        .padding(Theme.Spacing.tileInternalPadding)
        .hiveScheduleGroupedBorder()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hiveSchedule.reviewDay.\(day.day.rawValue)")
    }

    private func changeColor(for kind: HiveScheduleReviewChangeKind) -> DynamicColorValue {
        switch kind {
        case .unchanged: return Theme.StateColors.offlineStale
        case .valueChanged: return Theme.StateColors.warning
        case .added: return Theme.StateColors.success
        case .removed: return Theme.StateColors.critical
        }
    }
}
