import Foundation
import HomeCore
import Testing
@testable import HOMEos

/// Minimal adapter-double behind the real HomeController facade. It proves
/// the production backend bridge uses the schedule-specific forced refresh
/// path rather than the ordinary coalesced `refreshAll` contract.
private actor FakeHiveSchedulingAdapterForBackend: HiveSchedulingAdapter {
    let integrationID: IntegrationID = "hive.main"
    let kind: IntegrationKind = .hive

    private let events = AdapterEventBroadcaster()
    private let health = AdapterHealthBroadcaster(initial: .notConfigured)
    private var started = false
    private let device: Device
    private let refreshedDevice: Device
    private let heatingScheduleFixture: HiveWeeklySchedule
    private let hotWaterScheduleFixture: HiveWeeklySchedule

    private(set) var refreshScheduleDataCount = 0
    private(set) var refreshAllCount = 0
    private(set) var replacedHeatingSchedules: [HiveWeeklySchedule] = []
    private(set) var replacedHotWaterSchedules: [HiveWeeklySchedule] = []

    init(device: Device, refreshedDevice: Device) {
        self.device = device
        self.refreshedDevice = refreshedDevice
        heatingScheduleFixture = makeHiveScheduleTestFixture(kind: .heating)
        hotWaterScheduleFixture = makeHiveScheduleTestFixture(kind: .hotWater)
    }

    var isStarted: Bool { started }
    var healthSnapshot: AdapterHealth { health.health() }

    func start() async throws {
        started = true
    }

    func stop() async {
        started = false
    }

    func discoverDevices() async throws -> [Device] {
        [device]
    }

    func refreshAll() async throws {
        refreshAllCount += 1
    }

    func refresh(deviceID: DeviceID) async throws {}

    func execute(_ command: DeviceCommand, on deviceID: DeviceID) async throws -> CommandResult {
        CommandResult(deviceID: deviceID, command: command, status: .rejected, message: "Not used by schedule backend tests")
    }

    nonisolated func eventStream() -> AsyncStream<AdapterEvent> {
        events.stream()
    }

    nonisolated func healthStream() -> AsyncStream<AdapterHealth> {
        health.stream()
    }

    func refreshScheduleData() async throws -> [Device] {
        refreshScheduleDataCount += 1
        return [refreshedDevice]
    }

    func heatingSchedule(deviceID: DeviceID) async throws -> HiveWeeklySchedule {
        heatingScheduleFixture
    }

    func hotWaterSchedule(deviceID: DeviceID) async throws -> HiveWeeklySchedule {
        hotWaterScheduleFixture
    }

    func replaceHeatingSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule) async throws -> Device {
        replacedHeatingSchedules.append(schedule)
        return refreshedDevice
    }

    func replaceHotWaterSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule) async throws -> Device {
        replacedHotWaterSchedules.append(schedule)
        return refreshedDevice
    }
}

@MainActor
struct HiveScheduleBackendTests {
    @Test("Production backend load uses forced schedule data and returns refreshed device context")
    func productionBackendUsesForcedScheduleRefresh() async throws {
        let device = makeHiveScheduleTestDevice(kind: .heating)
        let refreshedDevice = makeDeviceDetailFixture(
            name: "Refreshed hall thermostat",
            capabilities: [.thermostat(ThermostatCapability(minimumCelsius: 7, maximumCelsius: 25))],
            values: [.thermostatMode: .string(ThermostatMode.schedule.rawValue)],
            integrationID: "hive.main"
        )
        let adapter = FakeHiveSchedulingAdapterForBackend(device: device, refreshedDevice: refreshedDevice)
        let controller = HomeController(
            persistence: try PersistenceController(),
            credentialStore: InMemoryCredentialStore()
        )
        await controller.registerAdapter(adapter, startObserving: false)
        let backend = HomeControllerHiveScheduleBackend(controller: controller)

        let result = try await backend.loadSchedule(device: device, kind: .heating)

        #expect(result.schedule.kind == .heating)
        #expect(result.device == refreshedDevice)
        #expect(await adapter.refreshScheduleDataCount == 1)
        #expect(await adapter.refreshAllCount == 0)
    }

    @Test("Production backend replacement keeps the independent hot-water adapter path distinct")
    func productionBackendReplacementUsesScheduleKindPath() async throws {
        let device = makeHiveScheduleTestDevice(kind: .hotWater)
        let adapter = FakeHiveSchedulingAdapterForBackend(device: device, refreshedDevice: device)
        let controller = HomeController(
            persistence: try PersistenceController(),
            credentialStore: InMemoryCredentialStore()
        )
        await controller.registerAdapter(adapter, startObserving: false)
        let backend = HomeControllerHiveScheduleBackend(controller: controller)
        let replacement = makeHiveScheduleTestFixture(kind: .hotWater)

        let refreshed = try await backend.replaceSchedule(device: device, with: replacement)

        #expect(refreshed == device)
        #expect(await adapter.replacedHotWaterSchedules == [replacement])
        #expect(await adapter.replacedHeatingSchedules.isEmpty)
    }
}
