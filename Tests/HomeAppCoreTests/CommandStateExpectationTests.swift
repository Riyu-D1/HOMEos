import Foundation
import HomeCore
import Testing
@testable import HomeAppCore

/// State-confirmation matchers decide when a submitted command counts as
/// applied. These tests pin the stricter boost rules so a stale or invented
/// device state can never be reported as a confirmed boost.
struct CommandStateExpectationTests {
    private func hiveDevice(
        values: [StateKey: StateValue],
        connectivity: DeviceConnectivity = .online,
        isReachable: Bool = true,
        isStale: Bool = false
    ) -> Device {
        Device(
            id: DeviceID(integrationID: "hive.main", nativeID: "hall-thermostat"),
            integrationID: "hive.main",
            nativeID: "hall-thermostat",
            name: "Hall thermostat",
            capabilities: [.thermostat(ThermostatCapability(minimumCelsius: 5, maximumCelsius: 32))],
            state: DeviceState(values: values, isReachable: isReachable, isStale: isStale, source: "hive.cloud"),
            connectivity: connectivity
        )
    }

    @Test("Boost is confirmed only when target matches within 0.05 °C and remaining time fits the request")
    func boostConfirmedWithinTolerance() {
        let command = DeviceCommand.startHeatingBoost(minutes: 60, targetCelsius: 21.0)

        let matching = hiveDevice(values: [
            .boostRemainingMinutes: .int(59),
            .targetTemperatureCelsius: .double(21.0)
        ])
        #expect(commandIsConfirmedByDevice(command, device: matching))

        // Hive reports whole/half degree steps; a value inside the tolerance
        // band is still the requested target.
        let insideTolerance = hiveDevice(values: [
            .boostRemainingMinutes: .int(60),
            .targetTemperatureCelsius: .double(21.04)
        ])
        #expect(commandIsConfirmedByDevice(command, device: insideTolerance))

        // A boost countdown may legitimately report one minute more than asked
        // (rounding / tick boundary) but not an arbitrary larger number.
        let oneMinuteOver = hiveDevice(values: [
            .boostRemainingMinutes: .int(61),
            .targetTemperatureCelsius: .double(21.0)
        ])
        #expect(commandIsConfirmedByDevice(command, device: oneMinuteOver))
    }

    @Test("Boost is not confirmed for a wrong target, wrong countdown or missing values")
    func boostRejectedWhenStateDoesNotMatch() {
        let command = DeviceCommand.startHeatingBoost(minutes: 60, targetCelsius: 21.0)

        let wrongTarget = hiveDevice(values: [
            .boostRemainingMinutes: .int(60),
            .targetTemperatureCelsius: .double(22.0)
        ])
        #expect(!commandIsConfirmedByDevice(command, device: wrongTarget))

        let outsideTolerance = hiveDevice(values: [
            .boostRemainingMinutes: .int(60),
            .targetTemperatureCelsius: .double(21.2)
        ])
        #expect(!commandIsConfirmedByDevice(command, device: outsideTolerance))

        // Zero remaining time means the boost is not running.
        let zeroRemaining = hiveDevice(values: [
            .boostRemainingMinutes: .int(0),
            .targetTemperatureCelsius: .double(21.0)
        ])
        #expect(!commandIsConfirmedByDevice(command, device: zeroRemaining))

        // Remaining far above the requested duration is not this boost.
        let longRemaining = hiveDevice(values: [
            .boostRemainingMinutes: .int(180),
            .targetTemperatureCelsius: .double(21.0)
        ])
        #expect(!commandIsConfirmedByDevice(command, device: longRemaining))

        let missingTarget = hiveDevice(values: [.boostRemainingMinutes: .int(60)])
        #expect(!commandIsConfirmedByDevice(command, device: missingTarget))

        let missingRemaining = hiveDevice(values: [.targetTemperatureCelsius: .double(21.0)])
        #expect(!commandIsConfirmedByDevice(command, device: missingRemaining))

        // A stale or offline snapshot never confirms a fresh write.
        let stale = hiveDevice(
            values: [.boostRemainingMinutes: .int(60), .targetTemperatureCelsius: .double(21.0)],
            isStale: true
        )
        #expect(!commandIsConfirmedByDevice(command, device: stale))

        let offline = hiveDevice(
            values: [.boostRemainingMinutes: .int(60), .targetTemperatureCelsius: .double(21.0)],
            connectivity: .offline
        )
        #expect(!commandIsConfirmedByDevice(command, device: offline))
    }

    @Test("Stopping a boost is confirmed when remaining time is absent, null or zero")
    func stopBoostConfirmation() {
        let command = DeviceCommand.stopHeatingBoost

        #expect(commandIsConfirmedByDevice(command, device: hiveDevice(values: [.boostRemainingMinutes: .int(0)])))
        #expect(commandIsConfirmedByDevice(command, device: hiveDevice(values: [.boostRemainingMinutes: .null])))
        #expect(commandIsConfirmedByDevice(command, device: hiveDevice(values: [:])))
        #expect(!commandIsConfirmedByDevice(command, device: hiveDevice(values: [.boostRemainingMinutes: .int(30)])))
    }

    @Test("Setpoint confirmation accepts half-degree rounding inside 0.05 °C and rejects a different target")
    func setpointConfirmation() {
        let command = DeviceCommand.setThermostatSetpoint(celsius: 20.5)

        #expect(commandIsConfirmedByDevice(command, device: hiveDevice(values: [.targetTemperatureCelsius: .double(20.5)])))
        #expect(commandIsConfirmedByDevice(command, device: hiveDevice(values: [.targetTemperatureCelsius: .double(20.54)])))
        #expect(!commandIsConfirmedByDevice(command, device: hiveDevice(values: [.targetTemperatureCelsius: .double(21.0)])))
        #expect(!commandIsConfirmedByDevice(command, device: hiveDevice(values: [:])))
    }
}
