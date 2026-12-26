import Foundation
import HomeCore
import Testing
@testable import HomeAppCore

@MainActor
func waitUntil(
    timeout: TimeInterval = 5.0,
    pollNanos: UInt64 = 10_000_000,
    condition: @MainActor () async -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() {
            return true
        }
        try? await Task.sleep(nanoseconds: pollNanos)
    }
    return await condition()
}

func makePowerDevice(
    nativeID: String = "lamp",
    integrationID: IntegrationID = "fake",
    roomID: RoomID? = nil,
    power: Bool = false,
    connectivity: DeviceConnectivity = .online,
    isReachable: Bool = true,
    isStale: Bool = false,
    additionalCapabilities: [Capability] = []
) -> Device {
    Device(
        id: DeviceID(integrationID: integrationID, nativeID: nativeID),
        integrationID: integrationID,
        nativeID: nativeID,
        roomID: roomID,
        name: "Test \(nativeID)",
        capabilities: [.power(PowerCapability())] + additionalCapabilities,
        state: DeviceState(
            values: [.power: .bool(power)],
            updatedAt: Date(timeIntervalSince1970: 1_000),
            isReachable: isReachable,
            isStale: isStale,
            source: "test"
        ),
        connectivity: connectivity
    )
}

func makeThermostatDevice(
    nativeID: String = "thermostat",
    integrationID: IntegrationID = "fake",
    roomID: RoomID? = nil,
    targetCelsius: Double = 19.0
) -> Device {
    Device(
        id: DeviceID(integrationID: integrationID, nativeID: nativeID),
        integrationID: integrationID,
        nativeID: nativeID,
        roomID: roomID,
        name: "Test thermostat",
        capabilities: [.thermostat(ThermostatCapability(minimumCelsius: 5, maximumCelsius: 30, modes: [.manual, .off]))],
        state: DeviceState(
            values: [
                .temperatureCelsius: .double(18.5),
                .targetTemperatureCelsius: .double(targetCelsius),
                .thermostatMode: .string(ThermostatMode.manual.rawValue)
            ],
            updatedAt: Date(timeIntervalSince1970: 1_000),
            isReachable: true,
            isStale: false,
            source: "test"
        ),
        connectivity: .online
    )
}

func makeFakeIntegrationInstance(enabled: Bool = false) -> IntegrationInstance {
    IntegrationInstance(
        id: "fake",
        kind: .tapo,
        displayName: "Fake Integration",
        isEnabled: enabled,
        health: AdapterHealth(state: .ready)
    )
}

func makeSeededController(
    devices: [Device],
    integrationInstance: IntegrationInstance? = nil
) async throws -> (persistence: PersistenceController, controller: HomeController, adapter: FakeIntegrationAdapter) {
    let persistence = try PersistenceController()
    if let integrationInstance {
        try await persistence.saveIntegration(integrationInstance)
    }
    let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())
    try await controller.start()

    let adapter = FakeIntegrationAdapter(devices: devices)
    await controller.registerAdapter(adapter)
    try await adapter.refreshAll()

    let expectedIDs = Set(devices.map(\.id))
    // CI runners execute the full package in parallel, including slow Hive SRP
    // tests. A one-second seed wait raced that load and failed main.
    let seeded = await waitUntil(timeout: 8.0) {
        let cachedDevices = await controller.devices()
        return expectedIDs.isSubset(of: Set(cachedDevices.map(\.id)))
    }
    try #require(seeded, "controller did not seed fake adapter devices")
    let healthSeeded = await waitUntil(timeout: 8.0) {
        await controller.adapterHealth()[adapter.integrationID] != nil
    }
    try #require(healthSeeded, "controller did not seed fake adapter health")
    return (persistence, controller, adapter)
}

func makeTestUserDefaults() -> (defaults: UserDefaults, suiteName: String) {
    let suiteName = "HomeAppCoreTests.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suiteName) else {
        preconditionFailure("Could not create test UserDefaults suite")
    }
    defaults.removePersistentDomain(forName: suiteName)
    return (defaults, suiteName)
}

func cleanupTestUserDefaults(_ defaults: UserDefaults, suiteName: String) {
    defaults.removePersistentDomain(forName: suiteName)
    defaults.synchronize()
}
