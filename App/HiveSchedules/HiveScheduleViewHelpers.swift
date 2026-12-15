import SwiftUI

/// Shared grouped-row border for schedule day/review cards. These groups sit
/// inside the single detail-background material layer, so they use an opaque
/// stroke rather than another material. Increase Contrast strengthens that
/// edge as required by the design-system fallback rules.
struct HiveScheduleGroupedBorder: ViewModifier {
    var explicitColor: Color? = nil

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increaseContrast: Bool {
        DeviceDetailAccessibility.isIncreasedContrast(colorSchemeContrast)
    }

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                    .strokeBorder(
                        explicitColor ?? (increaseContrast ? Theme.Colors.tileOffBorderFullStrength.color : Theme.Colors.separator.color),
                        lineWidth: increaseContrast ? Theme.Border.increaseContrastWidth : Theme.Border.hairlineWidth
                    )
            )
    }
}

extension View {
    func hiveScheduleGroupedBorder(color: Color? = nil) -> some View {
        modifier(HiveScheduleGroupedBorder(explicitColor: color))
    }
}
