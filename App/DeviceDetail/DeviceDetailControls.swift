import SwiftUI
import HomeCore

/// Detail-specific adjunct endpoint symbols. `flame` is already catalogued and
/// iPadOS-15-safe; `snowflake` is an SF Symbols 1-era monochrome glyph used as
/// the cool endpoint because iPadOS 15 has no purpose-built colour-temperature
/// endpoint pair. Physical iPadOS 15.8 symbol validation remains an explicit
/// design-system gate.
enum DeviceDetailEndpointSymbols {
    static let warm = "flame"
    static let cool = "snowflake"
    static let decrease = "minus"
    static let increase = "plus"
}

extension DeviceDetailExecutionState {
    func sliderRequestPhase(for capabilityKind: CapabilityKind) -> PillSliderRequestPhase {
        if isExecuting, let pendingCommand, pendingCommand.capabilityKind == capabilityKind {
            return .pending
        }
        if !isExecuting, failureCapability == capabilityKind {
            return .failed
        }
        return .idle
    }
}

/// Shown instead of a slider when a vendor reported equal, reversed or
/// non-finite bounds. The control is unavailable rather than trapping or
/// guessing a range.
struct UnavailableCapabilityControl: View {
    let explanation: String

    var body: some View {
        Label(explanation, systemImage: SymbolCatalog.status.warningDegraded.activeName)
            .font(.callout)
            .foregroundColor(Theme.Colors.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
    }
}

struct PendingCommandLabel: View {
    let copy: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var ringColor: SRGBColor {
        Theme.Colors.textSecondary.resolve(
            for: ThemeAppearance(colorScheme: colorScheme),
            increaseContrast: DeviceDetailAccessibility.isIncreasedContrast(colorSchemeContrast)
        )
    }

    var body: some View {
        HStack(spacing: Theme.PendingIndicator.ringToLabelSpacing) {
            // The design system deliberately uses a static full ring rather
            // than a spinning ProgressView: command progress is unknown, so a
            // continuous spinner would be decorative motion rather than state.
            TilePendingRing(foreground: ringColor)
                .accessibilityHidden(true)
            Text(copy)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(DeviceDetailPresentation.pendingAccessibilityValue))
    }
}

struct CommandFailureCopy: View {
    let copy: String
    var retry: (() -> Void)? = nil
    var dismiss: (() -> Void)? = nil

    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            HStack(alignment: .top, spacing: Theme.Spacing.headerToContent) {
                Image(systemName: SymbolCatalog.status.warningDegraded.activeName)
                    .foregroundColor(Theme.StateColors.warning.color)
                    .accessibilityHidden(true)
                Text(copy)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            if retry != nil || dismiss != nil {
                if TileGridLayout.isAccessibilityTextSize(sizeCategory) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.adjacentControlSeparation) {
                        actionButtons
                    }
                } else {
                    HStack(spacing: Theme.Spacing.adjacentControlSeparation) {
                        actionButtons
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var actionButtons: some View {
        if let retry {
            Button(action: retry) {
                DeviceDetailButtonLabel("Retry", systemName: SymbolCatalog.status.refresh.activeName)
            }
            .buttonStyle(.homeosDetail(.normal))
            .accessibilityIdentifier("deviceDetail.failure.retry")
        }
        if let dismiss {
            Button(action: dismiss) {
                DeviceDetailButtonLabel("Dismiss", systemName: nil)
            }
            .buttonStyle(.homeosDetail(.normal))
            .accessibilityIdentifier("deviceDetail.failure.dismiss")
        }
    }
}

/// Section-scoped pending feedback. Controls remain visible but disabled while
/// execution is in flight; this adjacent static ring plus progressive copy is
/// the single unconfirmed cue for the affected capability.
struct DeviceDetailPendingFeedback: View {
    let capabilityKind: CapabilityKind
    let executionState: DeviceDetailExecutionState

    var body: some View {
        if let copy = executionState.pendingCopy(for: capabilityKind) {
            PendingCommandLabel(copy: copy)
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
        }
    }
}

// MARK: - Power

struct PowerControl: View {
    let device: Device
    let capability: PowerCapability
    let executionState: DeviceDetailExecutionState
    let now: Date
    let onPropose: (DeviceCommandProposal) -> Void

    @Environment(\.colorScheme) private var colorScheme

    @Environment(\.sizeCategory) private var sizeCategory

    private var currentPower: Bool? {
        DeviceStateReader.bool(device, .power)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if let currentPower, capability.isWritable, !TileGridLayout.isAccessibilityTextSize(sizeCategory) {
                HStack(spacing: Theme.Spacing.controlRow) {
                    powerStatus
                    powerButton(targetOn: !currentPower, primary: true)
                }
            } else {
                powerStatus
                expandedActions
            }
        }
        .disabled(executionState.isExecuting)
    }

    private var powerStatus: some View {
        Text(statusCopy)
            .font(.headline)
            .foregroundColor(powerAccentColor.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var expandedActions: some View {
        if !capability.isWritable {
            Label("Power control is read-only on this device.", systemImage: SymbolCatalog.status.information.activeName)
                .font(.body)
                .foregroundColor(Theme.Colors.textSecondary.color)
        } else if let currentPower {
            powerButton(targetOn: !currentPower, primary: true)
        } else {
            Text("State unknown. Choose the power action you want to propose.")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
            powerButton(targetOn: true, primary: true)
            powerButton(targetOn: false, primary: false)
        }
    }

    private var statusCopy: String {
        let state = DeviceDetailPresentation.powerStateText(device: device)
        let availability = DeviceDetailPresentation.availability(device: device, now: now)
        if state == "State unknown" { return state }
        switch availability.level {
        case .offline, .stale, .unknown, .degraded:
            return "Last known \(state.lowercased())"
        case .online:
            return "Currently \(state.lowercased())"
        }
    }

    private var powerAccentColor: SRGBColor {
        let accent: Theme.CategoryAccent
        switch DeviceDetailSectionPlanner.category(for: device) {
        case .lights: accent = Theme.Accents.lights
        case .climateHeating: accent = Theme.Accents.climateHeating
        case .securityCamera: accent = Theme.Accents.securityCamera
        case .plugs: accent = Theme.Accents.plugs
        case .neutral: accent = Theme.Accents.neutral
        }
        return ThemeAppearance(colorScheme: colorScheme) == .dark ? accent.onDarkSurface : accent.onLightSurface
    }

    private func powerButton(targetOn: Bool, primary: Bool) -> some View {
        Button {
            onPropose(DeviceCommandProposalFactory.make(device: device, command: DeviceDetailCommandMapper.power(targetOn: targetOn)))
        } label: {
            DeviceDetailButtonLabel(targetOn ? "Turn on" : "Turn off", systemName: SymbolCatalog.spec(for: .power).activeName)
        }
        .buttonStyle(.homeosDetail(primary ? .primary : .normal))
        .accessibilityLabel("\(device.name), \(targetOn ? "turn on" : "turn off")")
        .disabled(executionState.isExecuting)
    }
}

// MARK: - Brightness

struct BrightnessControl: View {
    let device: Device
    let capability: BrightnessCapability
    let executionState: DeviceDetailExecutionState
    let formatters: DeviceDetailFormatters
    var rollbackToken: Int = 0
    let onPropose: (DeviceCommandProposal) -> Void

    private var currentPercent: Int {
        DeviceStateReader.int(device, .brightnessPercent) ?? capability.minimumPercent
    }

    private var hasValidRange: Bool {
        DeviceCapabilityBounds.isValidInclusiveRange(
            Double(capability.minimumPercent),
            Double(capability.maximumPercent),
            step: 1
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if !hasValidRange {
                UnavailableCapabilityControl(
                    explanation: "Brightness control is unavailable because this device reported an invalid brightness range."
                )
            } else {
                if DeviceStateReader.int(device, .brightnessPercent) == nil {
                    Text("State unknown. The indicator starts at the capability minimum until the device reports brightness.")
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                }
                PillSlider(
                    minimumValue: Double(capability.minimumPercent),
                    maximumValue: Double(capability.maximumPercent),
                    step: 1,
                    value: Double(currentPercent),
                    accessibilityLabel: "\(device.name) brightness",
                    formatValue: { formatters.percent(Int($0.rounded())) },
                    leadingSymbolName: SymbolCatalog.brightnessLowEndpoint,
                    trailingSymbolName: SymbolCatalog.brightnessHighEndpoint,
                    leadingAccessibilityLabel: "Decrease brightness",
                    trailingAccessibilityLabel: "Increase brightness",
                    accent: Theme.Accents.lights,
                    usesAccentFill: DeviceStateReader.int(device, .brightnessPercent) != nil,
                    isDisabled: executionState.isExecuting,
                    requestPhase: executionState.sliderRequestPhase(for: .brightness),
                    rollbackToken: rollbackToken
                ) { committed in
                    onPropose(DeviceCommandProposalFactory.make(
                        device: device,
                        command: DeviceDetailCommandMapper.brightness(percent: Int(committed.rounded())),
                        formatters: formatters
                    ))
                }
            }
        }
    }
}

// MARK: - Colour temperature

struct ColorTemperatureControl: View {
    let device: Device
    let capability: ColorTemperatureCapability
    let executionState: DeviceDetailExecutionState
    let formatters: DeviceDetailFormatters
    var rollbackToken: Int = 0
    let onPropose: (DeviceCommandProposal) -> Void

    private var currentKelvin: Int {
        DeviceStateReader.int(device, .colorTemperatureKelvin)
            ?? (capability.minimumKelvin + capability.maximumKelvin) / 2
    }

    private var hasValidRange: Bool {
        DeviceCapabilityBounds.isValidInclusiveRange(
            Double(capability.minimumKelvin),
            Double(capability.maximumKelvin),
            step: 100
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if !hasValidRange {
                UnavailableCapabilityControl(
                    explanation: "Colour temperature control is unavailable because this device reported an invalid colour-temperature range."
                )
            } else {
                if DeviceStateReader.int(device, .colorTemperatureKelvin) == nil {
                    Text("State unknown. The indicator starts in the middle of the supported range until the device reports colour temperature.")
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                }
                PillSlider(
                    minimumValue: Double(capability.minimumKelvin),
                    maximumValue: Double(capability.maximumKelvin),
                    step: 100,
                    value: Double(currentKelvin),
                    accessibilityLabel: "\(device.name) colour temperature",
                    formatValue: { formatters.kelvin(Int($0.rounded())) },
                    leadingSymbolName: DeviceDetailEndpointSymbols.warm,
                    trailingSymbolName: DeviceDetailEndpointSymbols.cool,
                    leadingAccessibilityLabel: "Warmer",
                    trailingAccessibilityLabel: "Cooler",
                    accent: Theme.Accents.lights,
                    usesAccentFill: DeviceStateReader.int(device, .colorTemperatureKelvin) != nil,
                    isDisabled: executionState.isExecuting,
                    requestPhase: executionState.sliderRequestPhase(for: .colorTemperature),
                    rollbackToken: rollbackToken
                ) { committed in
                    // The backend contract requires brightness to remain separate.
                    // In particular, Hive rejects atomic colour-temperature-plus-
                    // brightness writes, so this proposal never fills the optional
                    // brightness field.
                    onPropose(DeviceCommandProposalFactory.make(
                        device: device,
                        command: DeviceDetailCommandMapper.colorTemperature(kelvin: Int(committed.rounded())),
                        formatters: formatters
                    ))
                }
            }
        }
    }
}

// MARK: - HSV colour

struct ColorHSVControl: View {
    let device: Device
    let capability: ColorHSVCapability
    let executionState: DeviceDetailExecutionState
    let formatters: DeviceDetailFormatters
    let onPropose: (DeviceCommandProposal) -> Void

    private let initialHSV: HSVColorValue
    @State private var hsv: HSVColorValue
    @State private var pickerColor: Color

    init(
        device: Device,
        capability: ColorHSVCapability,
        executionState: DeviceDetailExecutionState,
        formatters: DeviceDetailFormatters,
        onPropose: @escaping (DeviceCommandProposal) -> Void
    ) {
        self.device = device
        self.capability = capability
        self.executionState = executionState
        self.formatters = formatters
        self.onPropose = onPropose
        let reported = DeviceDetailPresentation.reportedHSVState(device: device)
        let initial = HSVColorValue.fromBackend(
            hueDegrees: reported?.hueDegrees ?? 0,
            saturationPercent: reported?.saturationPercent ?? 0,
            brightnessPercent: DeviceStateReader.int(device, .brightnessPercent) ?? 100
        )
        self.initialHSV = initial
        _hsv = State(initialValue: initial)
        _pickerColor = State(initialValue: initial.swiftUIColor)
    }

    private struct Swatch: Identifiable {
        var id: String { name }
        let name: String
        let hue: Double
        let saturation: Double
        let color: Color
    }

    private static let swatches: [Swatch] = [
        Swatch(name: "red", hue: 0, saturation: 1, color: Color(red: 0.90, green: 0.18, blue: 0.18)),
        Swatch(name: "orange", hue: 30, saturation: 1, color: Color(red: 0.96, green: 0.55, blue: 0.14)),
        Swatch(name: "yellow", hue: 55, saturation: 1, color: Color(red: 0.96, green: 0.84, blue: 0.18)),
        Swatch(name: "green", hue: 120, saturation: 0.85, color: Color(red: 0.22, green: 0.72, blue: 0.32)),
        Swatch(name: "blue", hue: 220, saturation: 0.85, color: Color(red: 0.20, green: 0.42, blue: 0.90)),
        Swatch(name: "purple", hue: 280, saturation: 0.75, color: Color(red: 0.58, green: 0.28, blue: 0.82))
    ]

    /// A swatch counts as selected when the reported colour is within a few
    /// degrees of hue and a few percent of saturation. Comparing the rounded
    /// displayed values avoids claiming a match the light is not showing.
    private static func matchesCurrent(hsv: HSVColorValue, swatch: Swatch) -> Bool {
        let hueDifference = abs(hsv.hueDegrees - swatch.hue)
        let hueMatch = min(hueDifference, 360 - hueDifference) <= 8
        return hueMatch && abs(hsv.saturation - swatch.saturation) <= 0.12
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if DeviceDetailPresentation.reportedHSVState(device: device) == nil {
                Text("Colour state unknown. The picker starts at white until the device reports hue and saturation.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            }
            // Adaptive swatch row: six across a wide detail sheet, wrapping to
            // two rows on a narrow one or at accessibility text sizes. The
            // currently reported colour is ringed so the row is not just six
            // anonymous dots.
            LazyVGrid(
                columns: [GridItem(
                    .adaptive(minimum: 44, maximum: 72),
                    spacing: Theme.Spacing.controlRow,
                    alignment: .leading
                )],
                alignment: .leading,
                spacing: Theme.Spacing.controlRow
            ) {
                ForEach(Self.swatches) { swatch in
                    let isSelected = Self.matchesCurrent(hsv: hsv, swatch: swatch)
                    Button {
                        hsv = HSVColorValue(
                            hueDegrees: swatch.hue,
                            saturation: swatch.saturation,
                            brightness: hsv.brightness
                        )
                        pickerColor = hsv.swiftUIColor
                        onPropose(DeviceCommandProposalFactory.make(
                            device: device,
                            command: DeviceDetailCommandMapper.colorHSV(hsv: hsv, capability: capability),
                            formatters: formatters
                        ))
                    } label: {
                        Circle()
                            .fill(swatch.color)
                            .frame(width: 34, height: 34)
                            .overlay(
                                Circle()
                                    .stroke(
                                        isSelected ? Theme.Colors.textPrimary.color : Theme.Colors.textSecondary.color.opacity(0.35),
                                        lineWidth: isSelected ? 3 : 1
                                    )
                            )
                            .overlay {
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(.white)
                                }
                            }
                            .frame(minWidth: Theme.HitTarget.minimum, minHeight: Theme.HitTarget.minimum)
                    }
                    .buttonStyle(.plain)
                    .disabled(executionState.isExecuting)
                    .accessibilityLabel("Set \(device.name) to \(swatch.name)")
                    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                }
            }
            .accessibilityIdentifier("deviceDetail.color.swatches")

            ColorPicker("Colour", selection: $pickerColor, supportsOpacity: false)
                .font(.body)
                .disabled(executionState.isExecuting)
                .onChange(of: pickerColor) { newColor in
                    // iPadOS 15's native ColorPicker exposes continuous binding
                    // changes but no reliable "editing ended" transition. The
                    // conversion is therefore isolated here, local-only, and the
                    // explicit Set colour button below is the sole commit point.
                    if let converted = HSVColorValue(uiColor: UIColor(newColor)) {
                        hsv = converted
                    }
                }
                .onChange(of: initialHSV) { newValue in
                    hsv = newValue
                    pickerColor = newValue.swiftUIColor
                }

            Text("Hue \(formatters.degrees(hsv.backendHue(maximumHueDegrees: capability.maximumHueDegrees))) · Saturation \(formatters.percent(hsv.backendSaturationPercent()))")
                .font(.callout)
                .foregroundColor(Theme.Colors.textPrimary.color)

            Button {
                onPropose(DeviceCommandProposalFactory.make(
                    device: device,
                    command: DeviceDetailCommandMapper.colorHSV(hsv: hsv, capability: capability),
                    formatters: formatters
                ))
            } label: {
                DeviceDetailButtonLabel("Set colour", systemName: SymbolCatalog.spec(for: .colorHSV).activeName)
            }
            .buttonStyle(.homeosDetail(.normal))
            .disabled(executionState.isExecuting)
            .accessibilityLabel("Set \(device.name) colour")

            Text("Continuous picker movement is not sent. Brightness stays controlled separately.")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
        }
    }
}

// MARK: - Light effect

struct LightEffectControl: View {
    let device: Device
    let capability: LightEffectCapability
    let executionState: DeviceDetailExecutionState
    let onPropose: (DeviceCommandProposal) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increaseContrast: Bool {
        DeviceDetailAccessibility.isIncreasedContrast(colorSchemeContrast)
    }

    private var activeEffectID: String? {
        DeviceStateReader.string(device, .lightEffectID)
    }

    private func effectName(for effectID: String) -> String {
        device.metadata["tapo.effect.\(effectID)"] ?? effectID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if capability.effectIDs.isEmpty {
                Label("No light effects were reported for this device.", systemImage: SymbolCatalog.status.information.activeName)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            } else {
                Text(activeEffectID.map { "Active effect: \(effectName(for: $0))" } ?? "No effect is currently reported.")
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textPrimary.color)

                Menu {
                    ForEach(capability.effectIDs, id: \.self) { effectID in
                        Button(effectName(for: effectID)) {
                            onPropose(DeviceCommandProposalFactory.make(
                                device: device,
                                command: .setLightEffect(effectID: effectID)
                            ))
                        }
                    }
                    Button("No effect") {
                        onPropose(DeviceCommandProposalFactory.make(device: device, command: .clearLightEffect))
                    }
                } label: {
                    HStack(spacing: Theme.Spacing.controlRow) {
                        Image(systemName: SymbolCatalog.spec(for: .lightEffect).activeName)
                        Text("Choose light effect")
                            .font(.headline)
                        Spacer(minLength: 0)
                        Image(systemName: SymbolCatalog.status.moreMenu.activeName)
                    }
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .padding(.horizontal, Theme.Spacing.controlRow)
                    .frame(maxWidth: .infinity, minHeight: Theme.HitTarget.minimum)
                    .background(
                        ZStack {
                            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                .fill(Theme.Colors.tileOffFallback.color)
                            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                .strokeBorder(
                                    increaseContrast
                                        ? Theme.Colors.tileOffBorderFullStrength.resolve(for: ThemeAppearance(colorScheme: colorScheme), increaseContrast: true).color
                                        : Theme.Colors.separator.color,
                                    lineWidth: increaseContrast ? Theme.Border.increaseContrastWidth : Theme.Border.hairlineWidth
                                )
                        }
                    )
                }
                .accessibilityLabel("Choose light effect for \(device.name)")
                .disabled(executionState.isExecuting)
            }
        }
    }
}

// MARK: - Binary writable capabilities

/// Compact writable on/off control used for camera light and other binary
/// capability families. Sensitive users pass consequence copy so the control
/// never presents itself as an already-executing toggle.
struct BinaryCapabilityControl: View {
    let device: Device
    let capabilityKind: CapabilityKind
    let currentValue: Bool?
    let stateUnknownCopy: String
    let onTitle: String
    let offTitle: String
    let activeStateCopy: String
    let inactiveStateCopy: String
    let sensitiveHelpCopy: String?
    let destructiveWhenTurningOn: Bool
    let executionState: DeviceDetailExecutionState
    let makeCommand: (Bool) -> DeviceCommand
    let onPropose: (DeviceCommandProposal) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            Text(stateCopy)
                .font(.callout)
                .foregroundColor(Theme.Colors.textPrimary.color)

            if let currentValue {
                actionButton(targetValue: !currentValue)
            } else {
                Text(stateUnknownCopy)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                actionButton(targetValue: true)
                actionButton(targetValue: false)
            }

            if let sensitiveHelpCopy {
                Text(sensitiveHelpCopy)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            }
        }
    }

    private var stateCopy: String {
        guard let currentValue else { return "State unknown" }
        return currentValue ? activeStateCopy : inactiveStateCopy
    }

    private func actionButton(targetValue: Bool) -> some View {
        let title = targetValue ? onTitle : offTitle
        let role: DeviceDetailButtonRole = targetValue && destructiveWhenTurningOn ? .destructive : .normal
        return Button {
            onPropose(DeviceCommandProposalFactory.make(device: device, command: makeCommand(targetValue)))
        } label: {
            DeviceDetailButtonLabel(title, systemName: SymbolCatalog.spec(for: capabilityKind).name(isActive: targetValue))
        }
        .buttonStyle(.homeosDetail(role))
        .disabled(executionState.isExecuting)
        .accessibilityLabel("\(title), \(device.name)")
    }
}
