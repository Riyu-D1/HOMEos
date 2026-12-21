import SwiftUI

/// Total iPadOS-15-safe mapping for SwiftUI's native Increase Contrast
/// environment value. The current design system uses `colorSchemeContrast`;
/// no UIKit notification bridge is required.
enum IntegrationContrastAccessibility {
    static func isIncreased(_ contrast: ColorSchemeContrast) -> Bool {
        switch contrast {
        case .increased:
            return true
        case .standard:
            return false
        @unknown default:
            return false
        }
    }
}

extension IntegrationHealthTone {
    /// Semantic symbol color only. Status words remain in the primary or
    /// secondary text tokens, so state is never color-only.
    var symbolColor: Color {
        switch self {
        case .neutral:
            return Theme.Colors.textSecondary.color
        case .success:
            return Theme.StateColors.success.color
        case .warning:
            return Theme.StateColors.warning.color
        case .critical:
            return Theme.StateColors.critical.color
        case .offline:
            return Theme.StateColors.offlineStale.color
        case .authentication:
            return Theme.Colors.textSecondary.color
        }
    }
}

/// Opaque settings/list panel treatment. It intentionally does not add another
/// material layer: material is reserved for approved tile/bar/sheet surfaces.
struct IntegrationPanelModifier: ViewModifier {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increaseContrast: Bool {
        IntegrationContrastAccessibility.isIncreased(colorSchemeContrast)
    }

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                    .fill(Theme.Colors.surface.color)
            )
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                    .stroke(
                        increaseContrast ? Theme.Colors.tileOffBorderFullStrength.color : Theme.Colors.separator.color,
                        lineWidth: increaseContrast ? Theme.Border.increaseContrastWidth : Theme.Border.hairlineWidth
                    )
            )
    }
}

extension View {
    func integrationPanel() -> some View {
        modifier(IntegrationPanelModifier())
    }
}

/// Settings action button style using the mandated 12 pt radius, 44 pt minimum
/// height, Dynamic Type headline and bounded non-looping press feedback.
struct IntegrationActionButtonStyle: ButtonStyle {
    enum Emphasis {
        case primary
        case secondary
        case destructive
    }

    let emphasis: Emphasis
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increaseContrast: Bool {
        IntegrationContrastAccessibility.isIncreased(colorSchemeContrast)
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: Theme.HitTarget.minimum)
            .foregroundColor(foregroundColor)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(backgroundColor(isPressed: configuration.isPressed))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .stroke(borderColor, lineWidth: increaseContrast ? Theme.Border.increaseContrastWidth : Theme.Border.hairlineWidth)
            )
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(
                PressFeedbackScale.resolve(
                    isPressed: configuration.isPressed,
                    reduceMotion: reduceMotion
                )
            )
            .animation(
                PressFeedbackTiming.resolve(reduceMotion: reduceMotion).animation,
                value: configuration.isPressed
            )
    }

    private var foregroundColor: Color {
        switch emphasis {
        case .primary:
            return Theme.Colors.surface.color
        case .secondary:
            return Theme.Colors.textPrimary.color
        case .destructive:
            return Theme.StateColors.critical.color
        }
    }

    private func backgroundColor(isPressed: Bool) -> Color {
        switch emphasis {
        case .primary:
            return Theme.Colors.textPrimary.color.opacity(isPressed ? 0.78 : 1)
        case .secondary:
            return Theme.Colors.surface.color.opacity(isPressed ? 0.72 : 1)
        case .destructive:
            return Theme.Colors.surface.color.opacity(isPressed ? 0.72 : 1)
        }
    }

    private var borderColor: Color {
        switch emphasis {
        case .primary:
            return Theme.Colors.textPrimary.color.opacity(0.18)
        case .secondary:
            return increaseContrast ? Theme.Colors.tileOffBorderFullStrength.color : Theme.Colors.separator.color
        case .destructive:
            return Theme.StateColors.critical.color
        }
    }
}

extension ButtonStyle where Self == IntegrationActionButtonStyle {
    static func integrationAction(_ emphasis: IntegrationActionButtonStyle.Emphasis) -> IntegrationActionButtonStyle {
        IntegrationActionButtonStyle(emphasis: emphasis)
    }
}

struct IntegrationHealthStatusLabel: View {
    let presentation: IntegrationHealthPresentation
    var symbolSize: CGFloat = Theme.Tile.symbolSize

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.headerToContent) {
            Image(systemName: presentation.symbolName)
                .font(.system(size: symbolSize))
                .foregroundColor(presentation.tone.symbolColor)
                .frame(minWidth: symbolSize, minHeight: symbolSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(presentation.title)
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                Text(presentation.detail)
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(presentation.title). \(presentation.detail)")
    }
}
