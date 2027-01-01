import SwiftUI
import HomeAppCore
import HomeCore

/// Shared read-only row rendering. Rows are values produced by
/// `DeviceDetailPresentation`; no formatter construction, sorting or backend
/// access happens while rendering them.
struct ReadOnlyRowsView: View {
    let rows: [ReadOnlyValueRow]
    let updatedContext: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
                    if let symbolName = row.symbolName {
                        Image(systemName: symbolName)
                            .font(.title3)
                            .foregroundColor(Theme.Colors.textSecondary.color)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                        Text(row.title)
                            .font(.footnote)
                            .foregroundColor(Theme.Colors.textSecondary.color)
                        Text(row.value)
                            .font(.body)
                            .foregroundColor(Theme.Colors.textPrimary.color)
                        if let detail = row.detail {
                            Text(detail)
                                .font(.footnote)
                                .foregroundColor(Theme.Colors.textSecondary.color)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
            if let updatedContext {
                Text(updatedContext)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            }
        }
    }
}

/// Renders one capability-driven section. Unsupported capabilities are absent
/// from the plan entirely; capabilities that exist but expose no valid control
/// get explicit read-only/informational copy instead of disabled noise.
struct DeviceDetailSectionView: View {
    let device: Device
    let plan: DeviceDetailSectionPlan
    let integrationKind: IntegrationKind?
    let events: [DeviceDetailEvent]
    let executionState: DeviceDetailExecutionState
    let formatters: DeviceDetailFormatters
    let now: Date
    let onPropose: (DeviceCommandProposal) -> Void
    let scheduleEntry: HiveScheduleEntry?
    let onOpenSchedule: ((HiveScheduleEntry) -> Void)?
    var automation: DeviceAutomationViewState = DeviceAutomationViewState()
    var onAutomationIntent: (DeviceAutomationIntent) -> Void = { _ in }
    /// Hoisted editor presentation: sections request drafts be presented at
    /// the detail root because iPadOS 15 cannot populate sheet content whose
    /// modifier lives inside the detail scroll tree.
    var onPresentAutomationEditor: (AutomationEditorDraft) -> Void = { _ in }
    /// Deletion confirmations escalate alongside editors: nested `.alert`
    /// presentations inside the scrolled content silently fail to appear.
    var onPresentAutomationDeletion: (AutomationDeletionRequest) -> Void = { _ in }
    /// Sheet-owned rollback counter for unconfirmed slider proposals.
    var rollbackToken: Int = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            HStack(spacing: Theme.Spacing.headerToContent) {
                Image(systemName: SymbolCatalog.symbolName(for: plan.kind, isActive: isActive))
                    .font(.title3)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .accessibilityHidden(true)
                Text(plan.title)
                    .font(.title3)
                    .fontWeight(.semibold)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            content
            DeviceDetailPendingFeedback(capabilityKind: plan.kind, executionState: executionState)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shell.detail.section.\(plan.kind.rawValue)")
    }

    @ViewBuilder
    private var content: some View {
        switch plan.capability {
        case .power(let capability):
            PowerControl(
                device: device,
                capability: capability,
                executionState: executionState,
                now: now,
                onPropose: onPropose
            )
        case .brightness(let capability):
            BrightnessControl(
                device: device,
                capability: capability,
                executionState: executionState,
                formatters: formatters,
                rollbackToken: rollbackToken,
                onPropose: onPropose
            )
        case .colorHSV(let capability):
            ColorHSVControl(
                device: device,
                capability: capability,
                executionState: executionState,
                formatters: formatters,
                onPropose: onPropose
            )
        case .colorTemperature(let capability):
            ColorTemperatureControl(
                device: device,
                capability: capability,
                executionState: executionState,
                formatters: formatters,
                rollbackToken: rollbackToken,
                onPropose: onPropose
            )
        case .lightEffect(let capability):
            LightEffectControl(
                device: device,
                capability: capability,
                executionState: executionState,
                onPropose: onPropose
            )
        case .thermostat(let capability):
            ThermostatControl(
                device: device,
                capability: capability,
                executionState: executionState,
                formatters: formatters,
                rollbackToken: rollbackToken,
                onPropose: onPropose,
                scheduleEntry: scheduleEntry,
                onOpenSchedule: onOpenSchedule
            )
        case .heatingBoost(let capability):
            HeatingBoostControl(
                device: device,
                capability: capability,
                executionState: executionState,
                formatters: formatters,
                onPropose: onPropose
            )
        case .heatOnDemand:
            BinaryCapabilityControl(
                device: device,
                capabilityKind: .heatOnDemand,
                currentValue: DeviceStateReader.bool(device, .heatOnDemandEnabled),
                stateUnknownCopy: "Choose the Heat on Demand state you want to propose.",
                onTitle: "Turn Heat on Demand on",
                offTitle: "Turn Heat on Demand off",
                activeStateCopy: "Heat on Demand is on",
                inactiveStateCopy: "Heat on Demand is off",
                sensitiveHelpCopy: "This sensitive change can affect the whole heating zone and needs confirmation before HOMEos sends it.",
                destructiveWhenTurningOn: false,
                executionState: executionState,
                makeCommand: { .setHeatOnDemand($0) },
                onPropose: onPropose
            )
        case .hotWater(let capability):
            HotWaterControl(
                device: device,
                capability: capability,
                executionState: executionState,
                formatters: formatters,
                onPropose: onPropose,
                scheduleEntry: scheduleEntry,
                onOpenSchedule: onOpenSchedule
            )
        case .cameraLight:
            BinaryCapabilityControl(
                device: device,
                capabilityKind: .cameraLight,
                currentValue: DeviceStateReader.bool(device, .cameraLightOn),
                stateUnknownCopy: "Choose the camera-light state you want to propose.",
                onTitle: "Turn camera light on",
                offTitle: "Turn camera light off",
                activeStateCopy: "Camera light is on",
                inactiveStateCopy: "Camera light is off",
                sensitiveHelpCopy: nil,
                destructiveWhenTurningOn: false,
                executionState: executionState,
                makeCommand: { .setCameraLight($0) },
                onPropose: onPropose
            )
        case .siren:
            BinaryCapabilityControl(
                device: device,
                capabilityKind: .siren,
                currentValue: DeviceStateReader.bool(device, .sirenActive),
                stateUnknownCopy: "Choose the siren state you want to propose.",
                onTitle: "Turn siren on",
                offTitle: "Turn siren off",
                activeStateCopy: "Siren is active",
                inactiveStateCopy: "Siren is off",
                sensitiveHelpCopy: "The siren can be loud. This sensitive change needs confirmation before HOMEos sends it.",
                destructiveWhenTurningOn: true,
                executionState: executionState,
                makeCommand: { .setSiren($0) },
                onPropose: onPropose
            )
        case .deviceSchedule, .countdownTimer, .awayMode:
            DeviceAutomationSectionContent(
                kind: plan.kind,
                automation: automation,
                now: now,
                onIntent: onAutomationIntent,
                onPresentEditor: onPresentAutomationEditor,
                onPresentDeletion: onPresentAutomationDeletion
            )
        case .camera, .motionSensor, .temperatureSensor, .humiditySensor, .motionEvents,
             .dingEvents, .battery, .connectivity, .energyMetering, .contactSensor:
            let rows = DeviceDetailPresentation.readOnlyRows(
                for: plan.capability,
                device: device,
                events: events,
                integrationKind: DeviceDetailPresentation.resolvedIntegrationKind(device: device, explicit: integrationKind),
                now: now,
                formatters: formatters
            )
            if rows.isEmpty {
                Label("This capability is reported, but HOMEos does not expose a control for it.", systemImage: SymbolCatalog.status.information.activeName)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textSecondary.color)
            } else {
                ReadOnlyRowsView(
                    rows: rows,
                    updatedContext: DeviceDetailPresentation.updatedContext(device: device, now: now)
                )
            }
        }
    }

    private var isActive: Bool {
        switch plan.capability {
        case .power:
            return DeviceStateReader.bool(device, .power) == true
        case .brightness:
            return (DeviceStateReader.int(device, .brightnessPercent) ?? 0) > 0
        case .colorHSV, .colorTemperature, .lightEffect:
            return DeviceStateReader.bool(device, .power) == true
        case .thermostat, .heatingBoost, .heatOnDemand:
            return DeviceStateReader.heatingAction(device) == .heating
        case .hotWater:
            return (DeviceStateReader.int(device, .boostRemainingMinutes) ?? 0) > 0
        case .camera:
            return false
        case .motionSensor:
            return DeviceStateReader.bool(device, .motionDetected) == true
        case .temperatureSensor, .humiditySensor, .energyMetering:
            return false
        case .motionEvents, .dingEvents:
            return events.contains { event in
                event.kind == (plan.kind == .motionEvents ? .motion : .ding)
            }
        case .battery:
            return DeviceStateReader.bool(device, .batteryLow) == false
        case .connectivity:
            return device.connectivity == .online && device.state.isReachable
        case .contactSensor:
            return DeviceStateReader.bool(device, .contactOpen) == true
        case .cameraLight:
            return DeviceStateReader.bool(device, .cameraLightOn) == true
        case .siren:
            return DeviceStateReader.bool(device, .sirenActive) == true
        case .deviceSchedule:
            return automation.snapshot?.schedule?.rules.contains(where: \.isEnabled) == true
        case .countdownTimer:
            return automation.snapshot?.countdown?.rules.contains(where: \.isEnabled) == true
        case .awayMode:
            return automation.snapshot?.awayMode?.rules.contains(where: \.isEnabled) == true
        }
    }
}
