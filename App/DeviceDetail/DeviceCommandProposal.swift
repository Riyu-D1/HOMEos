import Foundation
import HomeCore

/// A user-proposed device command, before any execution wiring exists.
///
/// Detail controls emit this value instead of calling `HomeController`. A
/// later shell/model layer can pass it through the central sensitive-command
/// confirmation gate and then execute the canonical `DeviceCommand`. The exact
/// confirmation copy is created here, next to the control semantics, and is
/// tested independently of SwiftUI rendering.
struct DeviceCommandProposal: Identifiable, Equatable, Sendable {
    let id: UUID
    let deviceID: DeviceID
    let deviceName: String
    let command: DeviceCommand
    /// Canonical capability affected by the command, retained explicitly so
    /// shell/policy code does not need to reverse-engineer it from copy.
    let capabilityKind: CapabilityKind
    let sensitivity: CommandSensitivity
    /// Concise exact action summary, including the device and committed value.
    let summary: String
    /// Consequence text associated with the proposed command. Sensitive
    /// commands always receive explicit copy; normal commands normally omit it.
    let consequence: String?
    /// True for every backend-sensitive command. Normal commands do not
    /// require a confirmation step, although the shell still owns execution.
    let requiresConfirmation: Bool
    /// Confirmation-ready title for sensitive commands; nil for normal commands.
    let confirmationTitle: String?
    /// Consequence copy that must not be hidden inside an ordinary save action.
    let confirmationMessage: String?
    /// Short action label for the explicit confirmation button.
    let confirmationActionTitle: String?
}

enum DeviceCommandProposalFactory {
    static func make(
        device: Device,
        command: DeviceCommand,
        formatters: DeviceDetailFormatters = .default,
        id: UUID = UUID()
    ) -> DeviceCommandProposal {
        let copy = self.copy(deviceName: device.name, command: command, formatters: formatters)
        let requiresConfirmation = command.sensitivity == .sensitive
        return DeviceCommandProposal(
            id: id,
            deviceID: device.id,
            deviceName: device.name,
            command: command,
            capabilityKind: command.capabilityKind,
            sensitivity: command.sensitivity,
            summary: copy.summary,
            consequence: copy.consequence,
            requiresConfirmation: requiresConfirmation,
            confirmationTitle: requiresConfirmation ? "\(copy.summary)?" : nil,
            confirmationMessage: requiresConfirmation
                ? "\(copy.consequence ?? "This sensitive change can affect the household.") HOMEos will not send this sensitive command until you confirm."
                : nil,
            confirmationActionTitle: requiresConfirmation ? copy.confirmationActionTitle : nil
        )
    }

    private struct CommandCopy {
        var summary: String
        var consequence: String?
        var confirmationActionTitle: String
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private static func copy(
        deviceName: String,
        command: DeviceCommand,
        formatters: DeviceDetailFormatters
    ) -> CommandCopy {
        switch command {
        case .setPower(let on):
            return CommandCopy(
                summary: "\(on ? "Turn on" : "Turn off") \(deviceName)",
                consequence: nil,
                confirmationActionTitle: on ? "Turn on" : "Turn off"
            )
        case .setBrightness(let percent):
            return CommandCopy(
                summary: "Set \(deviceName) brightness to \(formatters.percent(percent))",
                consequence: nil,
                confirmationActionTitle: "Set brightness"
            )
        case .setColorHSV(let hue, let saturation, let brightness):
            var summary = "Set \(deviceName) colour to hue \(formatters.degrees(hue)), saturation \(formatters.percent(saturation))"
            if let brightness {
                summary += ", brightness \(formatters.percent(brightness))"
            }
            return CommandCopy(
                summary: summary,
                consequence: nil,
                confirmationActionTitle: "Set colour"
            )
        case .setColorTemperature(let kelvin, let brightness):
            var summary = "Set \(deviceName) colour temperature to \(formatters.kelvin(kelvin))"
            if let brightness {
                summary += " and brightness to \(formatters.percent(brightness))"
            }
            return CommandCopy(
                summary: summary,
                consequence: nil,
                confirmationActionTitle: "Set temperature"
            )
        case .setLightEffect(let effectID):
            return CommandCopy(
                summary: "Set \(deviceName) light effect to \(effectID)",
                consequence: nil,
                confirmationActionTitle: "Set effect"
            )
        case .clearLightEffect:
            return CommandCopy(
                summary: "Clear the light effect on \(deviceName)",
                consequence: nil,
                confirmationActionTitle: "Clear effect"
            )
        case .setThermostatSetpoint(let celsius):
            return CommandCopy(
                summary: "Change \(deviceName) heating target to \(formatters.celsius(celsius))",
                consequence: "The new target can affect household comfort and energy use. If the thermostat follows a schedule, later schedule slots may replace this target.",
                confirmationActionTitle: "Change target"
            )
        case .setThermostatMode(let mode):
            return CommandCopy(
                summary: "Set \(deviceName) heating mode to \(thermostatModeTitle(mode))",
                consequence: thermostatModeConsequence(mode),
                confirmationActionTitle: "Set mode"
            )
        case .startHeatingBoost(let minutes, let targetCelsius):
            return CommandCopy(
                summary: "Boost heating on \(deviceName) to \(formatters.celsius(targetCelsius)) for \(formatters.minuteCount(minutes))",
                consequence: "Boost temporarily overrides the current heating mode for exactly the duration shown. It can affect household comfort and energy use.",
                confirmationActionTitle: "Start boost"
            )
        case .stopHeatingBoost:
            return CommandCopy(
                summary: "Stop the heating boost on \(deviceName)",
                consequence: "Stopping boost ends the temporary override. Where the integration reports a previous mode, heating returns toward that mode.",
                confirmationActionTitle: "Stop boost"
            )
        case .setHeatOnDemand(let enabled):
            return CommandCopy(
                summary: "\(enabled ? "Turn on" : "Turn off") Heat on Demand for \(deviceName)",
                consequence: "Heat on Demand can turn the boiler on when a radiator asks for heat. Changing it can affect the whole heating zone.",
                confirmationActionTitle: enabled ? "Turn on" : "Turn off"
            )
        case .setHotWaterMode(let mode):
            return CommandCopy(
                summary: "Set \(deviceName) hot water mode to \(hotWaterModeTitle(mode))",
                consequence: hotWaterModeConsequence(mode),
                confirmationActionTitle: "Set mode"
            )
        case .startHotWaterBoost(let minutes):
            return CommandCopy(
                summary: "Boost hot water on \(deviceName) for \(formatters.minuteCount(minutes))",
                consequence: "Hot-water boost temporarily overrides the current hot-water mode for exactly the duration shown.",
                confirmationActionTitle: "Start boost"
            )
        case .stopHotWaterBoost:
            return CommandCopy(
                summary: "Stop the hot-water boost on \(deviceName)",
                consequence: "Stopping boost ends the temporary override. Where the integration reports a previous mode, hot water returns toward that mode.",
                confirmationActionTitle: "Stop boost"
            )
        case .setCameraLight(let on):
            return CommandCopy(
                summary: "\(on ? "Turn on" : "Turn off") the camera light for \(deviceName)",
                consequence: nil,
                confirmationActionTitle: on ? "Turn on" : "Turn off"
            )
        case .setSiren(let on):
            return CommandCopy(
                summary: "\(on ? "Activate" : "Turn off") the siren on \(deviceName)",
                consequence: "The siren can be loud and may alert or frighten people nearby.",
                confirmationActionTitle: on ? "Activate siren" : "Turn siren off"
            )
        }
    }

    static func thermostatModeTitle(_ mode: ThermostatMode) -> String {
        switch mode {
        case .schedule: return "Schedule"
        case .manual: return "Manual"
        case .heat: return "Heat"
        case .off: return "Off"
        }
    }

    static func hotWaterModeTitle(_ mode: HotWaterMode) -> String {
        switch mode {
        case .schedule: return "Schedule"
        case .manual: return "Manual"
        case .off: return "Off"
        }
    }

    private static func thermostatModeConsequence(_ mode: ThermostatMode) -> String {
        switch mode {
        case .schedule:
            return "Schedule mode resumes the existing heating schedule."
        case .manual:
            return "Manual mode holds the target temperature instead of following schedule changes."
        case .heat:
            return "Heat mode allows heating toward the target temperature."
        case .off:
            return "Off mode may stop heating until you choose another mode."
        }
    }

    private static func hotWaterModeConsequence(_ mode: HotWaterMode) -> String {
        switch mode {
        case .schedule:
            return "Schedule mode resumes the existing hot-water schedule."
        case .manual:
            return "Manual mode keeps hot-water heating on until the mode changes."
        case .off:
            return "Off mode stops normal hot-water heating until you choose another mode."
        }
    }
}
