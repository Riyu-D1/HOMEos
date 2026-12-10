import Foundation
import Testing
@testable import HomeCore

actor MockAdapter: IntegrationAdapter {
    let integrationID: IntegrationID = "mock"
    let kind: IntegrationKind = .tapo
    private let events = AdapterEventBroadcaster()
    private let health = AdapterHealthBroadcaster(initial: AdapterHealth(state: .ready))
    private var device: Device

    init(device: Device) {
        self.device = device
    }

    func start() async throws {}
    func stop() async {}

    func discoverDevices() async throws -> [Device] {
        [device]
    }

    func refreshAll() async throws {
        events.publish(.devicesChanged([device]))
    }

    func refresh(deviceID: DeviceID) async throws {}

    func execute(_ command: DeviceCommand, on deviceID: DeviceID) async throws -> CommandResult {
        if case .setPower(let on) = command {
            device.state[.power] = .bool(on)
            events.publish(.deviceStateChanged(device))
        }
        return CommandResult(deviceID: deviceID, command: command, status: .completed, refreshPerformed: true)
    }

    nonisolated func eventStream() -> AsyncStream<AdapterEvent> {
        events.stream()
    }

    nonisolated func healthStream() -> AsyncStream<AdapterHealth> {
        health.stream()
    }
}

struct HomeControllerTests {
    @Test func executeRoutesCommandToOwningAdapterAndCachesState() async throws {
        let persistence = try PersistenceController()
        let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())
        try await controller.start()
        let deviceID = DeviceID(integrationID: "mock", nativeID: "plug")
        let device = Device(
            id: deviceID,
            integrationID: "mock",
            nativeID: "plug",
            name: "Mock plug",
            capabilities: [.power(PowerCapability())]
        )
        let adapter = MockAdapter(device: device)
        await controller.registerAdapter(adapter)
        try await Task.sleep(nanoseconds: 50_000_000)
        try await adapter.refreshAll()
        var observedDevice: Device?
        for _ in 0..<20 {
            observedDevice = await controller.device(id: deviceID)
            if observedDevice != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(observedDevice != nil)

        let result = try await controller.execute(.setPower(true), on: deviceID)
        #expect(result.status == .completed)

        var cached: Device?
        for _ in 0..<20 {
            cached = await controller.device(id: deviceID)
            if cached?.state[.power]?.boolValue == true { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(cached?.state[.power]?.boolValue == true)
    }
}
