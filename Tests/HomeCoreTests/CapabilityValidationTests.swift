import Foundation
import Testing
@testable import HomeCore

struct CapabilityValidationTests {
    @Test func brightnessValidationRejectsOutOfRange() {
        let device = Device(
            id: DeviceID(integrationID: "tapo", nativeID: "bulb"),
            integrationID: "tapo",
            nativeID: "bulb",
            name: "Test bulb",
            capabilities: [.brightness(BrightnessCapability(minimumPercent: 1, maximumPercent: 100))]
        )
        #expect(throws: CommandValidationError.self) {
            try device.validate(.setBrightness(percent: 101))
        }
    }

    @Test func thermostatValidationUsesDeviceRange() throws {
        let device = Device(
            id: DeviceID(integrationID: "hive", nativeID: "heat"),
            integrationID: "hive",
            nativeID: "heat",
            name: "Heating",
            capabilities: [.thermostat(ThermostatCapability(minimumCelsius: 5, maximumCelsius: 32))]
        )
        try device.validate(.setThermostatSetpoint(celsius: 20.5))
        #expect(throws: CommandValidationError.self) {
            try device.validate(.setThermostatSetpoint(celsius: 33))
        }
    }

    @Test func unsupportedCapabilityIsRejected() {
        let device = Device(
            id: DeviceID(integrationID: "tapo", nativeID: "plug"),
            integrationID: "tapo",
            nativeID: "plug",
            name: "Plug",
            capabilities: [.power(PowerCapability())]
        )
        do {
            try device.validate(.setColorTemperature(kelvin: 4000, brightness: nil))
            Issue.record("Expected unsupported capability validation to throw")
        } catch let error as CommandValidationError {
            #expect(error == .unsupportedCapability(.colorTemperature))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
