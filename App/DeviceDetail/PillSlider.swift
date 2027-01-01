import SwiftUI

/// Conservative inline-value policy. At the default Large category the value
/// sits inside the 64 pt pill. At larger Dynamic Type categories it moves
/// below the pill so text can grow vertically without clipping or shrinking;
/// the pill itself remains a control and the detail surface scrolls.
enum PillSliderLayout {
    static func showsInlineValue(_ category: ContentSizeCategory) -> Bool {
        switch category {
        case .extraSmall, .small, .medium, .large:
            return true
        default:
            return false
        }
    }
}

/// Pure accessibility copy policy for the custom adjustable control. The
/// combined control explains how VoiceOver adjustment works, while endpoint
/// buttons never fall back to raw SF Symbol identifiers as spoken names.
enum PillSliderAccessibility {
    static let adjustmentHint = "Swipe up or down to adjust the value."
    static let decreaseEndpointFallbackLabel = "Decrease"
    static let increaseEndpointFallbackLabel = "Increase"

    static func endpointLabel(explicitLabel: String?, fallbackLabel: String) -> String {
        guard let explicitLabel,
              !explicitLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return fallbackLabel
        }
        return explicitLabel
    }
}

/// Tint + exact 0.98 press feedback for the endpoint buttons, with Reduce
/// Motion removing scale as required by the design primitives.
private struct PillEndpointButtonStyle: ButtonStyle {
    let normalColor: Color
    let pressedColor: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(configuration.isPressed ? pressedColor : normalColor)
            .scaleEffect(PressFeedbackScale.resolve(isPressed: configuration.isPressed, reduceMotion: reduceMotion))
            .animation(
                PressFeedbackTiming.resolve(reduceMotion: reduceMotion).animation,
                value: configuration.isPressed
            )
    }
}

/// Large owner-mandated pill slider for continuous controls.
///
/// Exact owner treatment: 40 pt radius, 64 pt default height, 16 pt horizontal
/// inset, optional 32 pt endpoint symbols, minimum width 280 pt and expansion
/// to detail width. Dragging updates only the local model/display. The
/// `onCommit` callback fires once on release; accessibility increment and
/// decrement are explicit actions and commit once immediately. No networking
/// or command execution exists in this control.
struct PillSlider: View {
    let minimumValue: Double
    let maximumValue: Double
    let step: Double
    let value: Double
    let accessibilityLabel: String
    let formatValue: (Double) -> String
    let leadingSymbolName: String?
    let trailingSymbolName: String?
    let leadingAccessibilityLabel: String?
    let trailingAccessibilityLabel: String?
    let accent: Theme.CategoryAccent
    /// True only when the backend has reported the value represented by the
    /// slider. Unknown fallback positions use a neutral fill rather than
    /// implying that an accent-coloured current value is confirmed.
    let usesAccentFill: Bool
    let isDisabled: Bool
    /// True for sliders whose commit becomes a device command. Local-only
    /// drafts (the boost target picker) opt out of pending/rollback tracking.
    let tracksPendingRequest: Bool
    let requestPhase: PillSliderRequestPhase
    /// Bumped by the sheet when an unconfirmed proposal is cancelled before it
    /// ever becomes a backend request (for example a dismissed confirmation).
    let rollbackToken: Int
    let onCommit: (Double) -> Void

    @State private var model: PillSliderModel
    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increaseContrast: Bool {
        DeviceDetailAccessibility.isIncreasedContrast(colorSchemeContrast)
    }

    init(
        minimumValue: Double,
        maximumValue: Double,
        step: Double,
        value: Double,
        accessibilityLabel: String,
        formatValue: @escaping (Double) -> String,
        leadingSymbolName: String? = nil,
        trailingSymbolName: String? = nil,
        leadingAccessibilityLabel: String? = nil,
        trailingAccessibilityLabel: String? = nil,
        accent: Theme.CategoryAccent,
        usesAccentFill: Bool = true,
        isDisabled: Bool = false,
        tracksPendingRequest: Bool = true,
        requestPhase: PillSliderRequestPhase = .idle,
        rollbackToken: Int = 0,
        onCommit: @escaping (Double) -> Void
    ) {
        self.minimumValue = minimumValue
        self.maximumValue = maximumValue
        self.step = step
        self.value = value
        self.accessibilityLabel = accessibilityLabel
        self.formatValue = formatValue
        self.leadingSymbolName = leadingSymbolName
        self.trailingSymbolName = trailingSymbolName
        self.leadingAccessibilityLabel = leadingAccessibilityLabel
        self.trailingAccessibilityLabel = trailingAccessibilityLabel
        self.accent = accent
        self.usesAccentFill = usesAccentFill
        self.isDisabled = isDisabled
        self.tracksPendingRequest = tracksPendingRequest
        self.requestPhase = requestPhase
        self.rollbackToken = rollbackToken
        self.onCommit = onCommit
        _model = State(initialValue: PillSliderModel(
            minimumValue: minimumValue,
            maximumValue: maximumValue,
            step: step,
            initialValue: value
        ))
    }

    var body: some View {
        VStack(alignment: .center, spacing: Theme.Spacing.headerToContent) {
            GeometryReader { geometry in
                track(width: geometry.size.width)
            }
            .frame(
                maxWidth: .infinity,
                minHeight: Theme.PillSlider.height,
                maxHeight: Theme.PillSlider.height
            )

            if !PillSliderLayout.showsInlineValue(sizeCategory) {
                Text(formatValue(model.displayedValue))
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: value) { newValue in
            model.synchronizeExternalValue(newValue)
        }
        .onChange(of: requestPhase) { phase in
            guard tracksPendingRequest else { return }
            if phase == .failed {
                model.reconcileAfterRequest(confirmedValue: value)
            }
        }
        .onChange(of: rollbackToken) { _ in
            guard tracksPendingRequest else { return }
            model.reconcileAfterRequest(confirmedValue: value)
        }
        .disabled(isDisabled)
    }

    private func track(width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.pillSlider, style: .continuous)
        let appearance = ThemeAppearance(colorScheme: colorScheme)
        let accentColor = appearance == .dark ? accent.onDarkSurface : accent.onLightSurface
        let fraction = model.displayedFraction
        let travelWidth = max(width - Theme.PillSlider.horizontalInset * 2, 0)
        let fillWidth = Theme.PillSlider.horizontalInset + travelWidth * CGFloat(fraction)
        let borderColor = increaseContrast
            ? Theme.Colors.tileOffBorderFullStrength.resolve(for: appearance, increaseContrast: true)
            : Theme.Colors.separator.resolve(for: appearance)
        let borderWidth = increaseContrast ? Theme.Border.increaseContrastWidth : Theme.Border.hairlineWidth
        let formattedValue = formatValue(model.displayedValue)

        return ZStack(alignment: .leading) {
            shape.fill(Theme.Colors.tileOffFallback.color)
            shape
                .fill(usesAccentFill ? accentColor.color.opacity(0.45) : Theme.Colors.tileOffPressedFallback.color)
                .frame(width: max(fillWidth, 0))
            shape.strokeBorder(borderColor.color, lineWidth: borderWidth)

            HStack(spacing: 0) {
                endpointButton(
                    symbolName: leadingSymbolName,
                    accessibilityLabel: leadingAccessibilityLabel,
                    fallbackAccessibilityLabel: PillSliderAccessibility.decreaseEndpointFallbackLabel,
                    action: { commit(model.decrement()) }
                )
                Spacer(minLength: 0)
                if PillSliderLayout.showsInlineValue(sizeCategory) {
                    Text(formattedValue)
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                endpointButton(
                    symbolName: trailingSymbolName,
                    accessibilityLabel: trailingAccessibilityLabel,
                    fallbackAccessibilityLabel: PillSliderAccessibility.increaseEndpointFallbackLabel,
                    action: { commit(model.increment()) }
                )
            }
            .padding(.horizontal, Theme.PillSlider.horizontalInset)
        }
        .clipShape(shape)
        .contentShape(shape)
        // The pill lives inside the vertically scrolling detail surface. A
        // SwiftUI DragGesture would own every touch that starts here and stop
        // the scroll view from panning, so direct manipulation uses a UIKit
        // pan that only begins for horizontal movement. Vertical pans fail it
        // and scroll; horizontal drags update locally and commit on release.
        .background(HorizontalPanReader(
            isEnabled: !isDisabled,
            onChanged: { locationX, trackWidth in
                model.updateDirectManipulation(
                    fraction: PillSliderModel.dragFraction(
                        locationX: locationX,
                        width: trackWidth,
                        horizontalInset: Theme.PillSlider.horizontalInset,
                        isRightToLeft: layoutDirection == .rightToLeft
                    )
                )
            },
            onEnded: { cancelled in
                guard !cancelled, !isDisabled else {
                    model.cancelDirectManipulation()
                    return
                }
                commit(model.endDirectManipulation())
            }
        ))
        // Expose the pill as one adjustable control rather than a confusing
        // cluster of decorative endpoint children. The visible endpoint
        // buttons remain real pointer/touch controls; assistive technologies
        // use this single label/value plus increment/decrement actions.
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(Text(formattedValue))
        .accessibilityHint(PillSliderAccessibility.adjustmentHint)
        .accessibilityAdjustableAction { direction in
            guard !isDisabled else { return }
            switch direction {
            case .increment:
                commit(model.increment())
            case .decrement:
                commit(model.decrement())
            @unknown default:
                break
            }
        }
    }

    private func endpointButton(
        symbolName: String?,
        accessibilityLabel: String?,
        fallbackAccessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Group {
            if let symbolName {
                Button(action: action) {
                    Image(systemName: symbolName)
                        .font(.system(size: Theme.PillSlider.symbolSize))
                        .frame(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PillEndpointButtonStyle(
                    normalColor: Theme.Colors.textPrimary.color,
                    pressedColor: accentColor().color
                ))
                .accessibilityLabel(PillSliderAccessibility.endpointLabel(
                    explicitLabel: accessibilityLabel,
                    fallbackLabel: fallbackAccessibilityLabel
                ))
            } else {
                Color.clear
                    .frame(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum)
                    .accessibilityHidden(true)
            }
        }
    }

    private func commit(_ commit: PillSliderCommit?) {
        guard let commit else { return }
        if !tracksPendingRequest {
            model.acceptPendingLocally()
        }
        onCommit(commit.value)
    }

    private func accentColor() -> SRGBColor {
        ThemeAppearance(colorScheme: colorScheme) == .dark ? accent.onDarkSurface : accent.onLightSurface
    }
}
