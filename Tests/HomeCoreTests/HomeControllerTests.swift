import Foundation
import Testing
@testable import HomeCore

actor MockAdapter: IntegrationAdapter {
    let integrationID: IntegrationID = "mock"
    let kind: IntegrationKind = .tapo
    private let events = AdapterEventBroadcaster()
    private let health = AdapterHealthBroadcaster(initial: AdapterHealth(state: .ready))
    private var device: Device
    private var includeDevice = true
    private(set) var startCount = 0
    private(set) var stopCount = 0

    init(device: Device) {
        self.device = device
    }

    func start() async throws {
        startCount += 1
    }

    func stop() async {
        stopCount += 1
    }

    func publishHealth(_ adapterHealth: AdapterHealth) {
        health.publish(adapterHealth)
    }

    func removeDevice() {
        includeDevice = false
    }

    func discoverDevices() async throws -> [Device] {
        includeDevice ? [device] : []
    }

    func refreshAll() async throws {
        events.publish(.devicesChanged(includeDevice ? [device] : []))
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

    @Test func configureIntegrationPersistsAndRestoresCanonicalAdapter() async throws {
        let persistence = try PersistenceController()
        let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())
        try await controller.start()

        let configured = try await controller.configureIntegration(.tapo)
        let id = IntegrationAdapterFactory.canonicalInstanceID(for: .tapo)
        #expect(configured is TapoAdapter)
        #expect(await controller.integration(id: id)?.kind == .tapo)
        #expect(await controller.integrations().count == 1)
        #expect(try await persistence.integrations().map { $0.id } == [id])

        let restarted = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())
        try await restarted.start()
        let restored = try #require(await restarted.adapter(id: id))
        #expect(restored is TapoAdapter)
        #expect(await restarted.integration(id: id)?.kind == .tapo)
    }

    @Test func integrationAdapterFactoryUsesCanonicalIDsAndRejectsUnsupportedKinds() throws {
        #expect(IntegrationAdapterFactory.canonicalInstanceID(for: .tapo).rawValue == "tapo.main")
        #expect(IntegrationAdapterFactory.canonicalInstanceID(for: .hive).rawValue == "hive.main")
        #expect(IntegrationAdapterFactory.canonicalInstanceID(for: .ring).rawValue == "ring.main")
        let store = InMemoryCredentialStore()
        let tapo = try IntegrationAdapterFactory.makeAdapter(for: IntegrationAdapterFactory.makeInstance(kind: .tapo), credentialStore: store)
        let hive = try IntegrationAdapterFactory.makeAdapter(for: IntegrationAdapterFactory.makeInstance(kind: .hive), credentialStore: store)
        let ring = try IntegrationAdapterFactory.makeAdapter(for: IntegrationAdapterFactory.makeInstance(kind: .ring), credentialStore: store)
        #expect(tapo is TapoAdapter)
        #expect(hive is HiveAdapter)
        #expect(ring is RingAdapter)
        #expect(throws: HomeCoreError.self) {
            _ = try IntegrationAdapterFactory.makeAdapter(for: IntegrationAdapterFactory.makeInstance(kind: .homeAssistant), credentialStore: store)
        }
    }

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


    @Test func adapterRefreshesPreserveAssignedRooms() async throws {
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
        try await adapter.refreshAll()

        var observedDevice: Device?
        for _ in 0..<20 {
            observedDevice = await controller.device(id: deviceID)
            if observedDevice != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let room = try await controller.createRoom(name: "Kitchen")
        try await controller.assignDevice(deviceID, to: room.id)
        try await adapter.refreshAll()

        var cached: Device?
        for _ in 0..<20 {
            cached = await controller.device(id: deviceID)
            if cached?.roomID == room.id { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(cached?.roomID == room.id)
    }


    @Test func devicesChangedPreservesMissingDevicesAcrossLossyRediscovery() async throws {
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
        try await adapter.refreshAll()

        for _ in 0..<20 {
            if await controller.device(id: deviceID) != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(await controller.device(id: deviceID) != nil)

        await adapter.removeDevice()
        try await adapter.refreshAll()
        var missing: Device?
        for _ in 0..<20 {
            missing = await controller.device(id: deviceID)
            if missing?.state.isStale == true && missing?.state.isReachable == false { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(missing != nil)
        #expect(missing?.state.isStale == true)
        #expect(missing?.state.isReachable == false)
        #expect(try await persistence.device(id: deviceID)?.state.isStale == true)
        #expect(try await persistence.device(id: deviceID)?.state.isReachable == false)
    }


    @Test func replacingAdapterCancelsDeviceAndHealthObservers() async throws {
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
        let first = MockAdapter(device: device)
        let second = MockAdapter(device: device)
        await controller.registerAdapter(first)
        await controller.registerAdapter(second)

        for _ in 0..<20 {
            if await controller.adapterHealth()["mock"]?.state == .ready { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        await first.publishHealth(AdapterHealth(state: .offline, message: "stale adapter"))
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await controller.adapterHealth()["mock"]?.state == .ready)
    }

    @Test func foregroundRestartAdaptersBeforeRefresh() async throws {
        let persistence = try PersistenceController()
        let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())
        try await controller.start()
        let device = Device(
            id: DeviceID(integrationID: "mock", nativeID: "plug"),
            integrationID: "mock",
            nativeID: "plug",
            name: "Mock plug",
            capabilities: [.power(PowerCapability())]
        )
        let adapter = MockAdapter(device: device)
        await controller.registerAdapter(adapter)

        await controller.applicationDidEnterBackground()
        #expect(await adapter.stopCount == 1)
        await controller.applicationDidEnterForeground()
        #expect(await adapter.startCount == 1)
    }
}
