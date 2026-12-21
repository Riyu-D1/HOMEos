import SwiftUI

/// Shared interpretation of SwiftUI's native iPadOS-15-safe contrast
/// environment. The design-system base uses `colorSchemeContrast` rather than
/// a custom UIKit bridge.
enum DeviceDetailAccessibility {
    static func isIncreasedContrast(_ contrast: ColorSchemeContrast) -> Bool {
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

/// Owner-mandated device-detail surface: exact 28 pt continuous radius, a
/// single sheet/detail material layer when transparency is allowed, and opaque
/// theme-token fallbacks under Reduce Transparency or Increase Contrast.
///
/// The surface deliberately does not add a shadow or a second material. Views
/// inside it must use opaque/neutral token fills rather than nesting another
/// material.
struct DeviceDetailSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increaseContrast: Bool {
        DeviceDetailAccessibility.isIncreasedContrast(colorSchemeContrast)
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
        let appearance = ThemeAppearance(colorScheme: colorScheme)
        let useOpaqueSurface = reduceTransparency || increaseContrast
        let borderColor: DynamicColorValue
        let borderWidth: CGFloat
        if increaseContrast {
            borderColor = Theme.Colors.tileOffBorderFullStrength
            borderWidth = Theme.Border.increaseContrastWidth
        } else {
            borderColor = Theme.Colors.separator
            borderWidth = Theme.Border.hairlineWidth
        }

        // Shape only the background. Masking the content also masks the
        // camera's Metal layer, which must composite directly on device.
        return content
            .background(
                ZStack {
                    if useOpaqueSurface {
                        shape.fill(Theme.Colors.surface.color)
                    } else {
                        shape.fill(.regularMaterial)
                    }
                    shape.strokeBorder(
                        borderColor.resolve(for: appearance, increaseContrast: increaseContrast).color,
                        lineWidth: borderWidth
                    )
                }
            )
    }
}

extension View {
    /// Applies the reusable 28 pt-radius device-detail surface. The caller is
    /// responsible for placing it in a system sheet/popover or over the
    /// dashboard; this component does not depend on post-iPadOS-15 detents.
    func deviceDetailSurface() -> some View {
        modifier(DeviceDetailSurfaceModifier())
    }
}

enum DeviceDetailButtonRole: Equatable, Sendable {
    case normal
    case primary
    case destructive
}

/// Button content that keeps icon-plus-text meaning while allowing Dynamic
/// Type text to wrap vertically instead of clipping or truncating inside the
/// 44 pt-minimum target.
struct DeviceDetailButtonLabel: View {
    let title: String
    let systemName: String?

    init(_ title: String, systemName: String? = nil) {
        self.title = title
        self.systemName = systemName
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.headerToContent) {
            if let systemName {
                Image(systemName: systemName)
                    .accessibilityHidden(true)
            }
            Text(title)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Rectangular detail-button treatment using the mandated 12 pt radius and
/// 44 pt minimum target. Fills and text are theme tokens; destructive actions
/// use the critical token as a cue plus explicit text, never colour alone.
struct DeviceDetailButtonStyle: ButtonStyle {
    let role: DeviceDetailButtonRole

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increaseContrast: Bool {
        DeviceDetailAccessibility.isIncreasedContrast(colorSchemeContrast)
    }

    func makeBody(configuration: Configuration) -> some View {
        let appearance = ThemeAppearance(colorScheme: colorScheme)
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)

        let fill: Color
        let foreground: Color
        switch role {
        case .primary, .normal, .destructive:
            // Detail buttons are actions, not current-state tiles. The owner
            // forbids using bright active/accent fills as decoration, so even
            // the primary action uses the neutral opaque control fill. Its
            // hierarchy comes from placement/copy and the stronger neutral
            // edge below; actual current values remain in status text and the
            // slider/category cues.
            fill = configuration.isPressed
                ? Theme.Colors.tileOffPressedFallback.color
                : Theme.Colors.tileOffFallback.color
            foreground = Theme.Colors.textPrimary.color
        }

        let borderColor: SRGBColor
        let borderWidth: CGFloat
        if increaseContrast {
            borderColor = Theme.Colors.tileOffBorderFullStrength.resolve(for: appearance, increaseContrast: true)
            borderWidth = Theme.Border.increaseContrastWidth
        } else if role == .destructive {
            borderColor = Theme.StateColors.critical.resolve(for: appearance, increaseContrast: increaseContrast)
            borderWidth = Theme.Border.hairlineWidth
        } else if role == .primary {
            borderColor = Theme.Colors.tileOffBorderFullStrength.resolve(for: appearance, increaseContrast: increaseContrast)
            borderWidth = Theme.Border.hairlineWidth
        } else {
            borderColor = Theme.Colors.separator.resolve(for: appearance, increaseContrast: increaseContrast)
            borderWidth = Theme.Border.hairlineWidth
        }

        return configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundColor(foreground)
            .padding(.horizontal, Theme.Spacing.controlRow)
            .frame(minHeight: Theme.HitTarget.minimum)
            .background(
                ZStack {
                    shape.fill(fill)
                    shape.strokeBorder(borderColor.color, lineWidth: borderWidth)
                }
            )
            .scaleEffect(PressFeedbackScale.resolve(isPressed: configuration.isPressed, reduceMotion: reduceMotion))
            .animation(
                PressFeedbackTiming.resolve(reduceMotion: reduceMotion).animation,
                value: configuration.isPressed
            )
    }
}

extension ButtonStyle where Self == DeviceDetailButtonStyle {
    static func homeosDetail(_ role: DeviceDetailButtonRole = .normal) -> DeviceDetailButtonStyle {
        DeviceDetailButtonStyle(role: role)
    }
}
