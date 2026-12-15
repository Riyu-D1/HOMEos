import SwiftUI
import HomeCore


struct HiveScheduleFactsView: View {
    let presentation: HiveSchedulePresentation

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text(presentation.timeZoneCopy)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
            Text("All seven days are shown. The week contains \(presentation.slotCountText). Each row is the time that value takes over when Schedule mode is active.")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hiveSchedule.facts")
    }
}

struct HiveScheduleProgressionView: View {
    let progression: HiveScheduleProgressionPresentation

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text("Now, next and later")
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                ForEach(progression.rows) { row in
                    HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
                        Text(row.title)
                            .font(.headline)
                            .foregroundColor(Theme.Colors.textPrimary.color)
                            .frame(minWidth: 56, alignment: .leading)
                        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                            Text("\(row.dayTitle) at \(row.timeText) · \(row.valueText)")
                                .font(.body)
                                .monospacedDigit()
                                .foregroundColor(Theme.Colors.textPrimary.color)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(row.detailText)
                                .font(.footnote)
                                .foregroundColor(Theme.Colors.textSecondary.color)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text(row.title))
                    .accessibilityValue(Text("\(row.dayTitle) at \(row.timeText), \(row.valueText). \(row.detailText)"))
                }
            }

            Text(progression.modeExplanation)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
            Text(progression.generatedAtText)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hiveSchedule.progression")
    }
}

struct HiveScheduleWeekView: View {
    let presentation: HiveSchedulePresentation

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text("Full week")
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            ForEach(presentation.days) { day in
                HiveScheduleDayCard(day: day)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hiveSchedule.week")
    }
}

private struct HiveScheduleDayCard: View {
    let day: HiveScheduleDayPresentation

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.controlRow) {
                Text(day.title)
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Spacing.controlRow)
                Text(day.slotCountText)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            }
            ForEach(day.slots) { slot in
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.controlRow) {
                    Text(slot.timeText)
                        .font(.body)
                        .monospacedDigit()
                        .foregroundColor(Theme.Colors.textPrimary.color)
                    Text(slot.valueText)
                        .font(.body)
                        .monospacedDigit()
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("\(day.title) slot"))
                .accessibilityValue(Text(slot.accessibilityText))
            }
        }
        .padding(Theme.Spacing.tileInternalPadding)
        .hiveScheduleGroupedBorder()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hiveSchedule.day.\(day.day.rawValue)")
    }
}
