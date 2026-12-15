import SwiftUI
import HomeCore

// MARK: - Thermostat / TRV

struct ThermostatControl: View {
    let device: Device
    let capability: ThermostatCapability
    let executionState: DeviceDetailExecutionState
    let formatters: DeviceDetailFormatters
    let onPropose: (DeviceCommandProposal) -> Void
    let scheduleEntry: HiveScheduleEntry?
    let onOpenSchedule: ((HiveScheduleEntry) -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    private var currentTemperature: Double? {
        DeviceStateReader.double(device, .temperatureCelsius)
    }

    private var targetTemperature: Double {
        DeviceStateReader.double(device, .targetTemperatureCelsius)
            ?? (capability.minimumCelsius + capability.maximumCelsius) / 2
    }

    private var currentMode: ThermostatMode? {
        DeviceStateReader.thermostatMode(device)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if let currentTemperature {
                Text(formatters.celsius(currentTemperature))
                    .font(.largeTitle)
                    .fontWeight(.semibold)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .accessibilityLabel("Current temperature")
                    .accessibilityValue(Text(formatters.celsius(currentTemperature)))
            } else {
                Text("Temperature unknown")
                    .font(.title3)
                    .foregroundColor(Theme.Colors.textPrimary.color)
            }

            HStack(spacing: Theme.Spacing.headerToContent) {
                Image(systemName: SymbolCatalog.spec(for: .heatOnDemand).name(isActive: DeviceStateReader.heatingAction(device) == .heating))
                    .foregroundColor((ThemeAppearance(colorScheme: colorScheme) == .dark ? Theme.Accents.climateHeating.onDarkSurface : Theme.Accents.climateHeating.onLightSurface).color)
                Text(DeviceDetailPresentation.heatingActionTitle(DeviceStateReader.heatingAction(device)))
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            }

            if DeviceStateReader.double(device, .targetTemperatureCelsius) == nil {
                Text("Target unknown. The indicator starts in the middle of the supported range until the device reports a target.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            }

            // The whole-week surface is a primary management path, not a
            // footnote below every target/mode action. Keep it directly after
            // the reported state and before interactive controls so it remains
            // visible without scrolling on the iPad-mini-sized detail surface.
            if let scheduleEntry, let onOpenSchedule {
                HiveScheduleEntryButton(
                    entry: scheduleEntry,
                    disabled: executionState.isExecuting
                ) {
                    onOpenSchedule(scheduleEntry)
                }
            }

            PillSlider(
                minimumValue: capability.minimumCelsius,
                maximumValue: capability.maximumCelsius,
                step: 0.5,
                value: targetTemperature,
                accessibilityLabel: "\(device.name) heating target",
                formatValue: formatters.celsius,
                leadingSymbolName: DeviceDetailEndpointSymbols.cool,
                trailingSymbolName: DeviceDetailEndpointSymbols.warm,
                leadingAccessibilityLabel: "Decrease heating target",
                trailingAccessibilityLabel: "Increase heating target",
                accent: Theme.Accents.climateHeating,
                usesAccentFill: DeviceStateReader.double(device, .targetTemperatureCelsius) != nil,
                isDisabled: executionState.isExecuting
            ) { committed in
                onPropose(DeviceCommandProposalFactory.make(
                    device: device,
                    command: DeviceDetailCommandMapper.thermostatSetpoint(celsius: committed),
                    formatters: formatters
                ))
            }

            if let currentMode {
                Text("Current mode: \(DeviceCommandProposalFactory.thermostatModeTitle(currentMode))")
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textPrimary.color)
            } else {
                Text("Mode unknown")
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            }

            ForEach(capability.modes, id: \.self) { mode in
                if mode != currentMode {
                    Button {
                        onPropose(DeviceCommandProposalFactory.make(
                            device: device,
                            command: .setThermostatMode(mode),
                            formatters: formatters
                        ))
                    } label: {
                        DeviceDetailButtonLabel("Use \(DeviceCommandProposalFactory.thermostatModeTitle(mode))", systemName: SymbolCatalog.spec(for: .thermostat).name(isActive: mode == currentMode))
                    }
                    .buttonStyle(.homeosDetail(.normal))
                    .disabled(executionState.isExecuting)
                }
            }

            Text("Heating target and mode changes need confirmation before HOMEos sends them. Schedule consequences are shown before confirmation.")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
        }
    }
}

// MARK: - Heating boost

struct HeatingBoostControl: View {
    let device: Device
    let capability: HeatingBoostCapability
    let executionState: DeviceDetailExecutionState
    let formatters: DeviceDetailFormatters
    let onPropose: (DeviceCommandProposal) -> Void

    @State private var targetCelsius: Double
    @State private var durationDraft: BoostDurationDraft

    private var reportedTarget: Double? {
        DeviceStateReader.double(device, .targetTemperatureCelsius)
    }

    init(
        device: Device,
        capability: HeatingBoostCapability,
        executionState: DeviceDetailExecutionState,
        formatters: DeviceDetailFormatters,
        onPropose: @escaping (DeviceCommandProposal) -> Void
    ) {
        self.device = device
        self.capability = capability
        self.executionState = executionState
        self.formatters = formatters
        self.onPropose = onPropose
        let initialTarget = DeviceStateReader.double(device, .targetTemperatureCelsius)
            ?? (capability.minimumCelsius + capability.maximumCelsius) / 2
        _targetCelsius = State(initialValue: PillSliderModel.quantizedClamped(
            initialTarget,
            minimum: capability.minimumCelsius,
            maximum: capability.maximumCelsius,
            step: 0.5
        ))
        _durationDraft = State(initialValue: BoostDurationDraft(maximumMinutes: capability.maximumMinutes))
    }

    private var remainingMinutes: Int? {
        DeviceStateReader.int(device, .boostRemainingMinutes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if let remainingMinutes, remainingMinutes > 0 {
                Label("Boost active · \(formatters.compactMinutes(remainingMinutes)) remaining", systemImage: SymbolCatalog.spec(for: .heatingBoost).activeName)
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                Button {
                    onPropose(DeviceCommandProposalFactory.make(
                        device: device,
                        command: .stopHeatingBoost,
                        formatters: formatters
                    ))
                } label: {
                    DeviceDetailButtonLabel("Review stop boost", systemName: SymbolCatalog.spec(for: .heatingBoost).activeName)
                }
                .buttonStyle(.homeosDetail(.normal))
                .disabled(executionState.isExecuting)
            }

            PillSlider(
                minimumValue: capability.minimumCelsius,
                maximumValue: capability.maximumCelsius,
                step: 0.5,
                value: targetCelsius,
                accessibilityLabel: "\(device.name) heating boost target",
                formatValue: formatters.celsius,
                leadingSymbolName: DeviceDetailEndpointSymbols.cool,
                trailingSymbolName: DeviceDetailEndpointSymbols.warm,
                leadingAccessibilityLabel: "Decrease boost target",
                trailingAccessibilityLabel: "Increase boost target",
                accent: Theme.Accents.climateHeating,
                isDisabled: executionState.isExecuting
            ) { committed in
                // Local draft only: choosing a boost target does not produce a
                // command until the explicit review action below.
                targetCelsius = committed
            }
            .onChange(of: reportedTarget) { newValue in
                if let newValue {
                    targetCelsius = PillSliderModel.quantizedClamped(
                        newValue,
                        minimum: capability.minimumCelsius,
                        maximum: capability.maximumCelsius,
                        step: 0.5
                    )
                }
            }

            HStack(spacing: Theme.Spacing.controlRow) {
                durationButton(systemName: DeviceDetailEndpointSymbols.decrease, label: "Decrease boost duration") {
                    durationDraft.decrement()
                }
                Text(formatters.compactMinutes(durationDraft.minutes))
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .frame(minWidth: Theme.HitTarget.minimum)
                durationButton(systemName: DeviceDetailEndpointSymbols.increase, label: "Increase boost duration") {
                    durationDraft.increment()
                }
            }
            .accessibilityElement(children: .contain)

            if let maximumMinutes = capability.maximumMinutes {
                Text("Boost duration can be up to \(formatters.compactMinutes(maximumMinutes)).")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            } else {
                Text("The backend does not report a boost-duration maximum. Review the exact duration before confirming.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            }

            Button {
                onPropose(DeviceCommandProposalFactory.make(
                    device: device,
                    command: .startHeatingBoost(minutes: durationDraft.minutes, targetCelsius: targetCelsius),
                    formatters: formatters
                ))
            } label: {
                DeviceDetailButtonLabel("Review heating boost", systemName: SymbolCatalog.spec(for: .heatingBoost).activeName)
            }
            .buttonStyle(.homeosDetail(.normal))
            .disabled(executionState.isExecuting)

            Text("Boost temporarily overrides the current heating mode. Nothing is sent until the sensitive command is confirmed.")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
        }
    }

    private func durationButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .frame(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum)
        }
        .buttonStyle(.homeosDetail(.normal))
        .disabled(executionState.isExecuting)
        .accessibilityLabel(label)
    }
}

// MARK: - Hot water

struct HotWaterControl: View {
    let device: Device
    let capability: HotWaterCapability
    let executionState: DeviceDetailExecutionState
    let formatters: DeviceDetailFormatters
    let onPropose: (DeviceCommandProposal) -> Void
    let scheduleEntry: HiveScheduleEntry?
    let onOpenSchedule: ((HiveScheduleEntry) -> Void)?

    @State private var boostDurationDraft = BoostDurationDraft()

    private var currentMode: HotWaterMode? {
        DeviceStateReader.hotWaterMode(device)
    }

    private var remainingMinutes: Int? {
        DeviceStateReader.int(device, .boostRemainingMinutes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if let currentMode {
                Text("Current mode: \(DeviceCommandProposalFactory.hotWaterModeTitle(currentMode))")
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textPrimary.color)
            } else {
                Text("Mode unknown")
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            }

            if let scheduleEntry, let onOpenSchedule {
                HiveScheduleEntryButton(
                    entry: scheduleEntry,
                    disabled: executionState.isExecuting
                ) {
                    onOpenSchedule(scheduleEntry)
                }
            }

            ForEach(capability.modes, id: \.self) { mode in
                if mode != currentMode {
                    Button {
                        onPropose(DeviceCommandProposalFactory.make(
                            device: device,
                            command: .setHotWaterMode(mode),
                            formatters: formatters
                        ))
                    } label: {
                        DeviceDetailButtonLabel("Use \(DeviceCommandProposalFactory.hotWaterModeTitle(mode))", systemName: SymbolCatalog.spec(for: .hotWater).name(isActive: mode == currentMode))
                    }
                    .buttonStyle(.homeosDetail(.normal))
                    .disabled(executionState.isExecuting)
                }
            }

            if let remainingMinutes, remainingMinutes > 0 {
                Label("Boost active · \(formatters.compactMinutes(remainingMinutes)) remaining", systemImage: SymbolCatalog.spec(for: .hotWater).activeName)
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                Button {
                    onPropose(DeviceCommandProposalFactory.make(
                        device: device,
                        command: .stopHotWaterBoost,
                        formatters: formatters
                    ))
                } label: {
                    DeviceDetailButtonLabel("Review stop boost", systemName: SymbolCatalog.spec(for: .hotWater).activeName)
                }
                .buttonStyle(.homeosDetail(.normal))
                .disabled(executionState.isExecuting)
            }

            if capability.supportsBoost {
                HStack(spacing: Theme.Spacing.controlRow) {
                    durationButton(systemName: DeviceDetailEndpointSymbols.decrease, label: "Decrease hot-water boost duration") {
                        boostDurationDraft.decrement()
                    }
                    Text(formatters.compactMinutes(boostDurationDraft.minutes))
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .frame(minWidth: Theme.HitTarget.minimum)
                    durationButton(systemName: DeviceDetailEndpointSymbols.increase, label: "Increase hot-water boost duration") {
                        boostDurationDraft.increment()
                    }
                }

                Button {
                    onPropose(DeviceCommandProposalFactory.make(
                        device: device,
                        command: .startHotWaterBoost(minutes: boostDurationDraft.minutes),
                        formatters: formatters
                    ))
                } label: {
                    DeviceDetailButtonLabel("Review hot-water boost", systemName: SymbolCatalog.spec(for: .hotWater).activeName)
                }
                .buttonStyle(.homeosDetail(.normal))
                .disabled(executionState.isExecuting)
            }

            Text("Hot-water mode and boost changes need confirmation. Schedule consequences are shown before anything is sent.")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
        }
    }

    private func durationButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .frame(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum)
        }
        .buttonStyle(.homeosDetail(.normal))
        .disabled(executionState.isExecuting)
        .accessibilityLabel(label)
    }
}
