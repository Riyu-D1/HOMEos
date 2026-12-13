import Foundation
import Testing
import HomeCore
@testable import HOMEos

/// Pins the command-proposal action model and exact confirmation-ready copy.
/// These proposals are the only output of detail controls in this branch; no
/// execution wiring is tested or implied.
struct DeviceDetailCommandProposalTests {
    private let fixedID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let formatters = DeviceDetailFormatters.test

    private func proposal(
        deviceName: String = "Test Device",
        command: DeviceCommand
    ) -> DeviceCommandProposal {
        let device = makeDeviceDetailFixture(name: deviceName, capabilities: [])
        return DeviceCommandProposalFactory.make(
            device: device,
            command: command,
            formatters: formatters,
            id: fixedID
        )
    }

    @Test func backendSensitivityMatrixIsPreserved() {
        let normal: [DeviceCommand] = [
            .setPower(true),
            .setBrightness(percent: 60),
            .setColorHSV(hue: 120, saturation: 80, brightness: nil),
            .setColorTemperature(kelvin: 2700, brightness: nil),
            .setLightEffect(effectID: "rainbow"),
            .clearLightEffect,
            .setCameraLight(true)
        ]
        for command in normal {
            #expect(command.sensitivity == .normal)
            #expect(proposal(command: command).capabilityKind == command.capabilityKind)
            #expect(!proposal(command: command).requiresConfirmation)
            #expect(proposal(command: command).confirmationTitle == nil)
        }

        let sensitive: [DeviceCommand] = [
            .setThermostatSetpoint(celsius: 21),
            .setThermostatMode(.manual),
            .startHeatingBoost(minutes: 30, targetCelsius: 22),
            .stopHeatingBoost,
            .setHeatOnDemand(true),
            .setHotWaterMode(.schedule),
            .startHotWaterBoost(minutes: 30),
            .stopHotWaterBoost,
            .setSiren(true)
        ]
        for command in sensitive {
            #expect(command.sensitivity == .sensitive)
            #expect(proposal(command: command).capabilityKind == command.capabilityKind)
            #expect(proposal(command: command).requiresConfirmation)
            #expect(proposal(command: command).consequence != nil)
            #expect(proposal(command: command).confirmationTitle != nil)
            #expect(proposal(command: command).confirmationMessage != nil)
            #expect(proposal(command: command).confirmationActionTitle != nil)
        }
    }

    @Test func proposalCarriesDeviceIdentityAndCommandUnchanged() {
        let command = DeviceCommand.setBrightness(percent: 60)
        let device = makeDeviceDetailFixture(name: "Kitchen Lamp", capabilities: [])
        let proposal = DeviceCommandProposalFactory.make(
            device: device,
            command: command,
            formatters: formatters,
            id: fixedID
        )
        #expect(proposal.id == fixedID)
        #expect(proposal.deviceID == device.id)
        #expect(proposal.deviceName == "Kitchen Lamp")
        #expect(proposal.command == command)
        #expect(proposal.capabilityKind == .brightness)
    }

    @Test func powerSummaryUsesExactDeviceAndAction() {
        #expect(proposal(deviceName: "Office Plug", command: .setPower(true)).summary == "Turn on Office Plug")
        #expect(proposal(deviceName: "Office Plug", command: .setPower(false)).summary == "Turn off Office Plug")
    }

    @Test func brightnessSummaryUsesPercentUnits() {
        #expect(proposal(deviceName: "Kitchen Lamp", command: .setBrightness(percent: 60)).summary == "Set Kitchen Lamp brightness to 60%")
    }

    @Test func hsvSummaryKeepsBrightnessSeparateWhenNil() {
        let command = DeviceCommand.setColorHSV(hue: 120, saturation: 80, brightness: nil)
        let summary = proposal(deviceName: "Kitchen Lamp", command: command).summary
        #expect(summary == "Set Kitchen Lamp colour to hue 120°, saturation 80%")
        #expect(!summary.contains("brightness"))
    }

    @Test func hsvSummaryCanRepresentOptionalBackendBrightness() {
        let command = DeviceCommand.setColorHSV(hue: 120, saturation: 80, brightness: 55)
        #expect(proposal(deviceName: "Kitchen Lamp", command: command).summary == "Set Kitchen Lamp colour to hue 120°, saturation 80%, brightness 55%")
    }

    @Test func colourTemperatureSummaryUsesKelvin() {
        #expect(proposal(deviceName: "Kitchen Lamp", command: .setColorTemperature(kelvin: 2700, brightness: nil)).summary == "Set Kitchen Lamp colour temperature to 2,700 K")
    }

    @Test func thermostatSetpointConfirmationNamesExactValueAndScheduleConsequence() {
        let proposal = proposal(deviceName: "Hall Thermostat", command: .setThermostatSetpoint(celsius: 21.5))
        #expect(proposal.summary == "Change Hall Thermostat heating target to 21.5°C")
        #expect(proposal.confirmationTitle == "Change Hall Thermostat heating target to 21.5°C?")
        #expect(proposal.confirmationMessage == "The new target can affect household comfort and energy use. If the thermostat follows a schedule, later schedule slots may replace this target. HOMEos will not send this sensitive command until you confirm.")
        #expect(proposal.confirmationActionTitle == "Change target")
    }

    @Test func thermostatModeConfirmationExplainsScheduleAndManualModes() {
        let schedule = proposal(deviceName: "Hall Thermostat", command: .setThermostatMode(.schedule))
        #expect(schedule.confirmationMessage == "Schedule mode resumes the existing heating schedule. HOMEos will not send this sensitive command until you confirm.")
        #expect(schedule.confirmationActionTitle == "Set mode")

        let manual = proposal(deviceName: "Hall Thermostat", command: .setThermostatMode(.manual))
        #expect(manual.confirmationMessage == "Manual mode holds the target temperature instead of following schedule changes. HOMEos will not send this sensitive command until you confirm.")
    }

    @Test func heatingBoostConfirmationNamesExactDurationAndTarget() {
        let proposal = proposal(
            deviceName: "Hall Thermostat",
            command: .startHeatingBoost(minutes: 30, targetCelsius: 22)
        )
        #expect(proposal.summary == "Boost heating on Hall Thermostat to 22.0°C for 30 minutes")
        #expect(proposal.confirmationTitle == "Boost heating on Hall Thermostat to 22.0°C for 30 minutes?")
        #expect(proposal.confirmationMessage == "Boost temporarily overrides the current heating mode for exactly the duration shown. It can affect household comfort and energy use. HOMEos will not send this sensitive command until you confirm.")
        #expect(proposal.confirmationActionTitle == "Start boost")
    }

    @Test func singularBoostMinuteUsesCorrectCopy() {
        let proposal = proposal(command: .startHeatingBoost(minutes: 1, targetCelsius: 20))
        #expect(proposal.summary.contains("for 1 minute"))
        #expect(!proposal.summary.contains("1 minutes"))
    }

    @Test func stopHeatingBoostExplainsPreviousModeFallback() {
        let proposal = proposal(deviceName: "Hall Thermostat", command: .stopHeatingBoost)
        #expect(proposal.summary == "Stop the heating boost on Hall Thermostat")
        #expect(proposal.confirmationMessage == "Stopping boost ends the temporary override. Where the integration reports a previous mode, heating returns toward that mode. HOMEos will not send this sensitive command until you confirm.")
    }

    @Test func heatOnDemandConfirmationExplainsZoneImpact() {
        let proposal = proposal(deviceName: "Main Heating", command: .setHeatOnDemand(true))
        #expect(proposal.summary == "Turn on Heat on Demand for Main Heating")
        #expect(proposal.confirmationMessage == "Heat on Demand can turn the boiler on when a radiator asks for heat. Changing it can affect the whole heating zone. HOMEos will not send this sensitive command until you confirm.")
    }

    @Test func hotWaterModeConfirmationExplainsScheduleAndOffConsequences() {
        let schedule = proposal(deviceName: "Hot Water", command: .setHotWaterMode(.schedule))
        #expect(schedule.confirmationMessage == "Schedule mode resumes the existing hot-water schedule. HOMEos will not send this sensitive command until you confirm.")

        let off = proposal(deviceName: "Hot Water", command: .setHotWaterMode(.off))
        #expect(off.confirmationMessage == "Off mode stops normal hot-water heating until you choose another mode. HOMEos will not send this sensitive command until you confirm.")
    }

    @Test func hotWaterBoostConfirmationNamesExactDuration() {
        let proposal = proposal(deviceName: "Hot Water", command: .startHotWaterBoost(minutes: 45))
        #expect(proposal.summary == "Boost hot water on Hot Water for 45 minutes")
        #expect(proposal.confirmationTitle == "Boost hot water on Hot Water for 45 minutes?")
        #expect(proposal.confirmationActionTitle == "Start boost")
    }

    @Test func sirenConfirmationIsSensitiveAndExplicit() {
        let proposal = proposal(deviceName: "Garden Camera", command: .setSiren(true))
        #expect(proposal.summary == "Activate the siren on Garden Camera")
        #expect(proposal.confirmationTitle == "Activate the siren on Garden Camera?")
        #expect(proposal.confirmationMessage == "The siren can be loud and may alert or frighten people nearby. HOMEos will not send this sensitive command until you confirm.")
        #expect(proposal.confirmationActionTitle == "Activate siren")
    }

    @Test func cameraLightRemainsNormalSensitivity() {
        let proposal = proposal(deviceName: "Garden Camera", command: .setCameraLight(false))
        #expect(proposal.summary == "Turn off the camera light for Garden Camera")
        #expect(!proposal.requiresConfirmation)
    }

    // MARK: Pure control-to-command mapping

    @Test func hsvMapperCommitsNilBrightnessBecauseBrightnessIsSeparate() {
        let hsv = HSVColorValue.fromBackend(hueDegrees: 120, saturationPercent: 80, brightnessPercent: 55)
        let command = DeviceDetailCommandMapper.colorHSV(hsv: hsv, capability: ColorHSVCapability())
        #expect(command == .setColorHSV(hue: 120, saturation: 80, brightness: nil))
    }

    @Test func hsvMapperRoundsAndClampsBackendIntegers() {
        let hsv = HSVColorValue(hueDegrees: 359.6, saturation: 1.2, brightness: 0.4)
        let command = DeviceDetailCommandMapper.colorHSV(
            hsv: hsv,
            capability: ColorHSVCapability(maximumHueDegrees: 360)
        )
        #expect(command == .setColorHSV(hue: 360, saturation: 100, brightness: nil))
    }

    @Test func colourTemperatureMapperNeverCombinesBrightness() {
        #expect(DeviceDetailCommandMapper.colorTemperature(kelvin: 2700) == .setColorTemperature(kelvin: 2700, brightness: nil))
    }

    @Test func continuousControlMappersProduceCanonicalCommands() {
        #expect(DeviceDetailCommandMapper.power(targetOn: true) == .setPower(true))
        #expect(DeviceDetailCommandMapper.brightness(percent: 60) == .setBrightness(percent: 60))
        #expect(DeviceDetailCommandMapper.thermostatSetpoint(celsius: 21.5) == .setThermostatSetpoint(celsius: 21.5))
    }
}
