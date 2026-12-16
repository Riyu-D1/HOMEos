import SwiftUI

/// Capability-section affordance for the adapter-specific Hive schedule
/// surface. It is rendered only from a prefiltered `HiveScheduleEntry` value;
/// tapping it sends an explicit open intent to the shell.
struct HiveScheduleEntryButton: View {
    let entry: HiveScheduleEntry
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            Button(action: action) {
                DeviceDetailButtonLabel(entry.buttonTitle, systemName: SymbolCatalog.schedule.activeName)
            }
            .buttonStyle(.homeosDetail(.normal))
            .disabled(disabled)
            .accessibilityIdentifier("deviceDetail.hiveSchedule.open.\(entry.kind.rawValue)")

            Text(entry.explanatoryCopy)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
    }
}
