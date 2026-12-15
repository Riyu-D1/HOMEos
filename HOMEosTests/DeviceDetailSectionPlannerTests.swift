import Testing
import HomeCore
@testable import HOMEos

/// Verifies capability-driven section planning: sections appear only for
/// reported capabilities, preserve a stable owner-facing order, deduplicate
/// repeated kinds and classify normal/sensitive/read-only/informational control
/// behavior without consulting device names or models.
struct DeviceDetailSectionPlannerTests {

    @Test func allCapabilitiesProduceEverySectionInStableOrder() {
        let device = makeDeviceDetailFixture(capabilities: makeAllCapabilitiesFixture())
        let kinds = DeviceDetailSectionPlanner.plan(device: device).map(\.kind)
        #expect(kinds == [
            .power,
            .brightness,
            .colorHSV,
            .colorTemperature,
            .lightEffect,
            .deviceSchedule,
            .countdownTimer,
            .awayMode,
            .thermostat,
            .heatingBoost,
            .heatOnDemand,
            .hotWater,
            .cameraLight,
            .siren,
            .camera,
            .motionSensor,
            .temperatureSensor,
            .humiditySensor,
            .contactSensor,
            .motionEvents,
            .dingEvents,
            .energyMetering,
            .battery,
            .connectivity
        ])
        #expect(kinds.count == CapabilityKind.allCases.count)
    }

    @Test func unsupportedCapabilitiesAreOmitted() {
        let device = makeDeviceDetailFixture(capabilities: [
            .power(PowerCapability()),
            .battery(BatteryCapability())
        ])
        let kinds = DeviceDetailSectionPlanner.plan(device: device).map(\.kind)
        #expect(kinds == [.power, .battery])
        #expect(!kinds.contains(.colorTemperature))
        #expect(!kinds.contains(.camera))
        #expect(!kinds.contains(.thermostat))
    }

    @Test func deviceWithNoCapabilitiesProducesNoSections() {
        let device = makeDeviceDetailFixture(capabilities: [])
        #expect(DeviceDetailSectionPlanner.plan(device: device).isEmpty)
    }

    @Test func duplicateCapabilityKindsUseFirstCapabilityOnce() {
        let device = makeDeviceDetailFixture(capabilities: [
            .brightness(BrightnessCapability(minimumPercent: 10, maximumPercent: 90)),
            .brightness(BrightnessCapability(minimumPercent: 1, maximumPercent: 100)),
            .power(PowerCapability()),
            .power(PowerCapability(isWritable: false))
        ])
        let plans = DeviceDetailSectionPlanner.plan(device: device)
        #expect(plans.map(\.kind) == [.power, .brightness])
        guard case .brightness(let brightness) = plans[1].capability else {
            Issue.record("expected brightness capability")
            return
        }
        #expect(brightness.minimumPercent == 10)
    }

    @Test func writablePowerRoleReflectsCapabilityWritability() {
        let writable = DeviceDetailSectionPlanner.role(for: .power(PowerCapability(isWritable: true)))
        let readOnly = DeviceDetailSectionPlanner.role(for: .power(PowerCapability(isWritable: false)))
        #expect(writable == .writable)
        #expect(readOnly == .readOnly)
    }

    @Test func normalWritableRolesMatchBackendCommands() {
        for capability in [
            Capability.brightness(BrightnessCapability()),
            .colorHSV(ColorHSVCapability()),
            .colorTemperature(ColorTemperatureCapability(minimumKelvin: 2200, maximumKelvin: 6500)),
            .lightEffect(LightEffectCapability(effectIDs: ["rainbow"])),
            .cameraLight(CameraLightCapability())
        ] {
            #expect(DeviceDetailSectionPlanner.role(for: capability) == .writable)
        }
    }

    @Test func automationSectionsAreWritableButNotBackendCommands() {
        // Schedules, timers and away mode are user-editable through the
        // documented automation adapter helpers rather than DeviceCommand
        // proposals. They are writable sections, but they are not part of the
        // backend sensitive-command family: the editing form is itself the
        // deliberate user action and deletion carries its own confirmation.
        for capability in [
            Capability.deviceSchedule(DeviceScheduleCapability()),
            .countdownTimer(CountdownTimerCapability()),
            .awayMode(AwayModeCapability())
        ] {
            #expect(DeviceDetailSectionPlanner.role(for: capability) == .writable)
        }
    }

    @Test func automationTitlesMatchVendorNaming() {
        #expect(DeviceDetailSectionPlanner.title(for: .deviceSchedule) == "Schedule")
        #expect(DeviceDetailSectionPlanner.title(for: .countdownTimer) == "Timer")
        #expect(DeviceDetailSectionPlanner.title(for: .awayMode) == "Away mode")
    }

    @Test func sensitiveRolesMatchBackendSensitiveCommandFamilies() {
        for capability in [
            Capability.thermostat(ThermostatCapability()),
            .heatingBoost(HeatingBoostCapability()),
            .heatOnDemand(HeatOnDemandCapability()),
            .hotWater(HotWaterCapability()),
            .siren(SirenCapability())
        ] {
            #expect(DeviceDetailSectionPlanner.role(for: capability) == .sensitive)
        }
    }

    @Test func readOnlyAndInformationalRolesCoverStateCapabilities() {
        let readOnly: [Capability] = [
            .motionSensor(MotionSensorCapability()),
            .temperatureSensor(TemperatureSensorCapability()),
            .humiditySensor(HumiditySensorCapability()),
            .motionEvents(EventCapability()),
            .dingEvents(EventCapability()),
            .battery(BatteryCapability()),
            .connectivity(ConnectivityCapability()),
            .energyMetering(EnergyMeteringCapability(measurementKeys: [])),
            .contactSensor(ContactSensorCapability())
        ]
        for capability in readOnly {
            #expect(DeviceDetailSectionPlanner.role(for: capability) == .readOnly)
        }
        #expect(DeviceDetailSectionPlanner.role(for: .camera(CameraCapability(
            supportsSnapshot: true,
            supportsLiveStream: false,
            supportsRecordingHistory: false
        ))) == .informational)
    }

    @Test func ownerFacingTitlesAreExplicitAndDisambiguateThermostat() {
        #expect(DeviceDetailSectionPlanner.title(for: .colorTemperature) == "Colour temperature")
        #expect(DeviceDetailSectionPlanner.title(for: .thermostat) == "Heating")
        #expect(DeviceDetailSectionPlanner.title(for: .heatOnDemand) == "Heat on Demand")
        #expect(DeviceDetailSectionPlanner.title(for: .dingEvents) == "Doorbell events")
    }

    @Test func categorySelectionIsCapabilityDriven() {
        let light = makeDeviceDetailFixture(name: "Not a light name", capabilities: [
            .brightness(BrightnessCapability())
        ])
        #expect(DeviceDetailSectionPlanner.category(for: light) == .lights)

        let heating = makeDeviceDetailFixture(capabilities: [.hotWater(HotWaterCapability())])
        #expect(DeviceDetailSectionPlanner.category(for: heating) == .climateHeating)

        let camera = makeDeviceDetailFixture(capabilities: [.camera(CameraCapability(
            supportsSnapshot: false,
            supportsLiveStream: false,
            supportsRecordingHistory: false
        ))])
        #expect(DeviceDetailSectionPlanner.category(for: camera) == .securityCamera)

        let plug = makeDeviceDetailFixture(capabilities: [.power(PowerCapability())])
        #expect(DeviceDetailSectionPlanner.category(for: plug) == .plugs)

        let sensor = makeDeviceDetailFixture(capabilities: [.temperatureSensor(TemperatureSensorCapability())])
        #expect(DeviceDetailSectionPlanner.category(for: sensor) == .neutral)
    }

    @Test func primarySymbolUsesLightPresenceOnlyWhenLightingCapabilityExists() {
        let light = makeDeviceDetailFixture(name: "Kitchen plug", capabilities: [
            .power(PowerCapability()),
            .brightness(BrightnessCapability())
        ])
        #expect(DeviceDetailSectionPlanner.primarySymbolSpec(device: light).activeName == "lightbulb.fill")

        let plug = makeDeviceDetailFixture(name: "Kitchen lamp name but no light capability", capabilities: [
            .power(PowerCapability())
        ])
        #expect(DeviceDetailSectionPlanner.primarySymbolSpec(device: plug).activeName == "power")
    }

    @Test func detailEndpointSymbolsAvoidForbiddenPostIPadOS15Names() {
        #expect(DeviceDetailEndpointSymbols.warm == "flame")
        #expect(DeviceDetailEndpointSymbols.cool == "snowflake")
        #expect(DeviceDetailEndpointSymbols.decrease == "minus")
        #expect(DeviceDetailEndpointSymbols.increase == "plus")
        for name in [
            DeviceDetailEndpointSymbols.warm,
            DeviceDetailEndpointSymbols.cool,
            DeviceDetailEndpointSymbols.decrease,
            DeviceDetailEndpointSymbols.increase
        ] {
            #expect(!SymbolCatalog.isForbiddenOnIPadOS15(name))
        }
    }
}
