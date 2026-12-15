import Foundation
import HomeCore

/// Shared fixture factory for device-detail tests. Values are synthetic and
/// clearly local to the test bundle; no live integration data is used.
func makeDeviceDetailFixture(
    name: String = "Test Device",
    capabilities: [Capability],
    values: [StateKey: StateValue] = [:],
    connectivity: DeviceConnectivity = .online,
    isReachable: Bool = true,
    isStale: Bool = false,
    updatedAt: Date = Date(timeIntervalSince1970: 1_000_000_000),
    integrationID: IntegrationID = "test.main",
    metadata: [String: String] = [:]
) -> Device {
    Device(
        id: DeviceID(integrationID: integrationID, nativeID: "fixture-1"),
        integrationID: integrationID,
        nativeID: "fixture-1",
        name: name,
        capabilities: capabilities,
        state: DeviceState(
            values: values,
            updatedAt: updatedAt,
            isReachable: isReachable,
            isStale: isStale,
            source: "tests"
        ),
        connectivity: connectivity,
        metadata: metadata
    )
}

func makeAllCapabilitiesFixture() -> [Capability] {
    [
        .power(PowerCapability()),
        .brightness(BrightnessCapability(minimumPercent: 1, maximumPercent: 100)),
        .colorHSV(ColorHSVCapability()),
        .colorTemperature(ColorTemperatureCapability(minimumKelvin: 2200, maximumKelvin: 6500)),
        .lightEffect(LightEffectCapability(effectIDs: ["rainbow"])),
        .thermostat(ThermostatCapability()),
        .heatingBoost(HeatingBoostCapability(maximumMinutes: 120)),
        .heatOnDemand(HeatOnDemandCapability()),
        .hotWater(HotWaterCapability()),
        .camera(CameraCapability(supportsSnapshot: true, supportsLiveStream: false, supportsRecordingHistory: true)),
        .motionSensor(MotionSensorCapability()),
        .temperatureSensor(TemperatureSensorCapability()),
        .humiditySensor(HumiditySensorCapability()),
        .motionEvents(EventCapability(expiresAfterSeconds: 180)),
        .dingEvents(EventCapability(expiresAfterSeconds: 180)),
        .battery(BatteryCapability()),
        .connectivity(ConnectivityCapability()),
        .energyMetering(EnergyMeteringCapability(measurementKeys: ["currentPowerWatts", "todayEnergyKWh", "monthEnergyKWh"])),
        .contactSensor(ContactSensorCapability()),
        .cameraLight(CameraLightCapability()),
        .siren(SirenCapability()),
        .deviceSchedule(DeviceScheduleCapability()),
        .countdownTimer(CountdownTimerCapability()),
        .awayMode(AwayModeCapability())
    ]
}
