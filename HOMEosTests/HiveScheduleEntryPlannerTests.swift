import Foundation
import HomeCore
import Testing
@testable import HOMEos

struct HiveScheduleEntryPlannerTests {
    @Test("Hive thermostats and TRVs enter schedules through the thermostat capability")
    func hiveThermostatHasHeatingEntry() {
        let device = makeDeviceDetailFixture(
            capabilities: [.thermostat(ThermostatCapability(minimumCelsius: 5, maximumCelsius: 32))],
            integrationID: "hive.main"
        )

        let entries = HiveScheduleEntryPlanner.entries(for: device, integrationKind: nil)

        #expect(entries.count == 1)
        #expect(entries.first?.kind == .heating)
        #expect(entries.first?.minimumHeatingCelsius == 5)
        #expect(entries.first?.maximumHeatingCelsius == 32)
    }

    @Test("Hive hot water enters schedules through the hot-water capability")
    func hiveHotWaterHasHotWaterEntry() {
        let device = makeDeviceDetailFixture(
            capabilities: [.hotWater(HotWaterCapability())],
            integrationID: "hive.main"
        )

        let entries = HiveScheduleEntryPlanner.entries(for: device, integrationKind: .hive)

        #expect(entries.count == 1)
        #expect(entries.first?.kind == .hotWater)
    }

    @Test("A Hive device can expose both independent capability-path entries")
    func hiveDeviceCanExposeBothEntries() {
        let device = makeDeviceDetailFixture(
            capabilities: [
                .thermostat(ThermostatCapability()),
                .hotWater(HotWaterCapability())
            ],
            integrationID: "hive.main"
        )

        let kinds = HiveScheduleEntryPlanner.entries(for: device, integrationKind: .hive).map(\.kind)

        #expect(kinds == [.heating, .hotWater])
    }

    @Test("Tapo TRVs do not gain a Hive-only schedule entry merely because they are thermostats")
    func tapoThermostatHasNoHiveEntry() {
        let device = makeDeviceDetailFixture(
            capabilities: [.thermostat(ThermostatCapability())],
            integrationID: "tapo.main"
        )

        #expect(HiveScheduleEntryPlanner.entries(for: device, integrationKind: .tapo).isEmpty)
    }

    @Test("Missing or contradictory integration metadata does not synthesise support")
    func nonHiveMetadataHasNoEntry() {
        let device = makeDeviceDetailFixture(
            capabilities: [.thermostat(ThermostatCapability())],
            integrationID: "ring.main"
        )

        #expect(HiveScheduleEntryPlanner.entries(for: device, integrationKind: nil).isEmpty)
    }
}
