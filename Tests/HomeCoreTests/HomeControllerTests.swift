import Foundation
import GRDB
import Testing
@testable import HomeCore

final class SQLStatementRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var statements: [String] = []

    func record(_ statement: String) {
        lock.lock()
        statements.append(statement)
        lock.unlock()
    }

    func reset() {
        lock.lock()
        statements.removeAll()
        lock.unlock()
    }

    func count(containing needle: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return statements.filter { $0.contains(needle) }.count
    }
}

actor MockAdapter: IntegrationAdapter, SigningOutAdapter {
    let integrationID: IntegrationID
    let kind: IntegrationKind = .tapo
    private let events = AdapterEventBroadcaster()
    private let health = AdapterHealthBroadcaster(initial: AdapterHealth(state: .ready))
    private var device: Device
    private var includeDevice = true
    private var started = false
    private let refreshDelayNanos: UInt64
    private let subsequentRefreshDelayNanos: UInt64
    private let executionDelayNanos: UInt64
    private let subsequentExecutionDelayNanos: UInt64
    private var refreshCount = 0
    private var executionCount = 0
    private var rejectedCommands: Set<DeviceCommand> = []
    private var refreshError: Error?
    private var startError: Error?
    private var holdFirstRefresh = false
    private var firstRefreshReleaseRequested = false
    private var firstRefreshContinuation: CheckedContinuation<Void, Never>?
    private var holdFirstExecution = false
    private var firstExecutionReleaseRequested = false
    private var firstExecutionContinuation: CheckedContinuation<Void, Never>?
    private var startErrorHealthState: AdapterHealthState = .offline
    private var startErrorRetryAt: Date?
    private(set) var executedCommands: [DeviceCommand] = []
    var isStarted: Bool { started }
    var healthSnapshot: AdapterHealth { health.health() }
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var signOutCount = 0

    init(
        device: Device,
        integrationID: IntegrationID = "mock",
        refreshDelayNanos: UInt64 = 0,
        subsequentRefreshDelayNanos: UInt64? = nil,
        executionDelayNanos: UInt64 = 0,
        subsequentExecutionDelayNanos: UInt64? = nil
    ) {
        self.device = device
        self.integrationID = integrationID
        self.refreshDelayNanos = refreshDelayNanos
        self.subsequentRefreshDelayNanos = subsequentRefreshDelayNanos ?? refreshDelayNanos
        self.executionDelayNanos = executionDelayNanos
        self.subsequentExecutionDelayNanos = subsequentExecutionDelayNanos ?? executionDelayNanos
    }

    func start() async throws {
        guard !started else { return }
        startCount += 1
        if let startError {
            health.publish(AdapterHealth(state: startErrorHealthState, retryAt: startErrorHealthState == .offline ? startErrorRetryAt : nil))
            throw startError
        }
        started = true
    }

    func stop() async {
        started = false
        stopCount += 1
    }

    func signOut() async throws {
        signOutCount += 1
        health.publish(.notConfigured)
    }

    func publishHealth(_ adapterHealth: AdapterHealth) {
        health.publish(adapterHealth)
    }

    func replaceDevice(_ replacement: Device) {
        device = replacement
    }

    func publishDeviceState(_ replacement: Device) {
        device = replacement
        events.publish(.deviceStateChanged(replacement))
    }

    func removeDevice() {
        includeDevice = false
    }

    func reject(_ command: DeviceCommand) {
        rejectedCommands.insert(command)
    }

    func setRefreshError(_ error: Error?) {
        refreshError = error
    }

    func setStartError(_ error: Error?, healthState: AdapterHealthState = .offline, retryAt: Date? = nil) {
        startError = error
        startErrorHealthState = healthState
        startErrorRetryAt = retryAt
    }

    func discoverDevices() async throws -> [Device] {
        includeDevice ? [device] : []
    }

    func refreshCallCount() -> Int {
        refreshCount
    }

    func executionCallCount() -> Int {
        executionCount
    }

    func holdFirstRefreshForTest() {
        holdFirstRefresh = true
        firstRefreshReleaseRequested = false
    }

    func releaseFirstRefreshForTest() {
        firstRefreshReleaseRequested = true
        firstRefreshContinuation?.resume()
        firstRefreshContinuation = nil
    }

    func holdFirstExecutionForTest() {
        holdFirstExecution = true
        firstExecutionReleaseRequested = false
    }

    func releaseFirstExecutionForTest() {
        firstExecutionReleaseRequested = true
        firstExecutionContinuation?.resume()
        firstExecutionContinuation = nil
    }

    func refreshAll() async throws {
        let isFirst = refreshCount == 0
        let delay = isFirst ? refreshDelayNanos : subsequentRefreshDelayNanos
        refreshCount += 1
        if isFirst && holdFirstRefresh {
            if !firstRefreshReleaseRequested {
                await withCheckedContinuation { continuation in
                    firstRefreshContinuation = continuation
                }
            }
        } else if delay > 0 {
            try? await Task.sleep(nanoseconds: delay)
        }
        if let refreshError {
            throw refreshError
        }
        events.publish(.devicesChanged(includeDevice ? [device] : []))
    }

    func refresh(deviceID: DeviceID) async throws {}

    func execute(_ command: DeviceCommand, on deviceID: DeviceID) async throws -> CommandResult {
        let isFirst = executionCount == 0
        let delay = isFirst ? executionDelayNanos : subsequentExecutionDelayNanos
        executionCount += 1
        if isFirst && holdFirstExecution {
            if !firstExecutionReleaseRequested {
                await withCheckedContinuation { continuation in
                    firstExecutionContinuation = continuation
                }
            }
        } else if delay > 0 {
            try? await Task.sleep(nanoseconds: delay)
        }
        executedCommands.append(command)
        if rejectedCommands.contains(command) {
            return CommandResult(deviceID: deviceID, command: command, status: .rejected, message: "Command rejected by mock")
        }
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

    @Test func integrationAdapterFactoryUsesCanonicalIDsForSupportedKinds() throws {
        #expect(IntegrationKind.allCases == [.tapo, .hive, .ring])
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


    @Test func repeatedUnchangedAdapterHealthUpdatesSnapshotWithoutDuplicateActivityEvents() async throws {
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

        let firstReadyAt = Date(timeIntervalSince1970: 100)
        let duplicateReadyAt = Date(timeIntervalSince1970: 200)
        await adapter.publishHealth(AdapterHealth(state: .ready, updatedAt: firstReadyAt))
        await adapter.publishHealth(AdapterHealth(state: .ready, updatedAt: duplicateReadyAt))
        try await Task.sleep(nanoseconds: 50_000_000)

        var events = await controller.recentEvents(limit: 50)
        #expect(events.filter { $0.kind == .adapterHealthChanged }.count == 1)
        #expect(await controller.adapterHealth()[adapter.integrationID]?.updatedAt == duplicateReadyAt)

        await adapter.publishHealth(AdapterHealth(state: .ready, message: "Recovered with detail"))
        for _ in 0..<20 {
            events = await controller.recentEvents(limit: 50)
            if events.filter({ $0.kind == .adapterHealthChanged }).count == 2 { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(events.filter { $0.kind == .adapterHealthChanged }.count == 2)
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
        #expect(await first.stopCount == 1)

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

    @Test func foregroundStartDoesNotDuplicateInitialAdapterSync() async throws {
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

        await controller.applicationDidEnterForeground()
        #expect(await adapter.startCount == 1)
        #expect(await adapter.refreshCallCount() == 0)

        await controller.applicationDidEnterBackground()
        await controller.applicationDidEnterForeground()
        #expect(await adapter.startCount == 2)
        #expect(await adapter.refreshCallCount() == 0)
    }

    @Test func foregroundRefreshesAdapterThatWasAlreadyStarted() async throws {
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
        try await adapter.start()
        await controller.registerAdapter(adapter)

        await controller.applicationDidEnterForeground()
        #expect(await adapter.startCount == 1)
        #expect(await adapter.refreshCallCount() == 1)
    }

    @Test func foregroundRetriesFailedAdapterStartUntilItSucceeds() async throws {
        let persistence = try PersistenceController()
        let controller = HomeController(
            persistence: persistence,
            credentialStore: InMemoryCredentialStore(),
            adapterStartRetryInterval: 0.05
        )
        try await controller.start()
        let device = Device(
            id: DeviceID(integrationID: "mock", nativeID: "plug"),
            integrationID: "mock",
            nativeID: "plug",
            name: "Mock plug",
            capabilities: [.power(PowerCapability())]
        )
        let adapter = MockAdapter(device: device)
        await adapter.setStartError(HomeCoreError.deviceUnavailable("network offline"))
        await controller.registerAdapter(adapter)

        await controller.applicationDidEnterForeground()
        #expect(await adapter.startCount == 1)
        #expect(await adapter.refreshCallCount() == 0)

        await adapter.setStartError(nil)
        for _ in 0..<20 {
            if await adapter.startCount >= 2 { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(await adapter.startCount >= 2)
        #expect(await adapter.isStarted)
        await controller.applicationDidEnterBackground()
    }

    @Test func foregroundStartRetryHonoursAdapterRetryAt() async throws {
        let persistence = try PersistenceController()
        let controller = HomeController(
            persistence: persistence,
            credentialStore: InMemoryCredentialStore(),
            adapterStartRetryInterval: 0.01
        )
        try await controller.start()
        let device = Device(
            id: DeviceID(integrationID: "mock", nativeID: "plug"),
            integrationID: "mock",
            nativeID: "plug",
            name: "Mock plug",
            capabilities: [.power(PowerCapability())]
        )
        let adapter = MockAdapter(device: device)
        await adapter.setStartError(
            HomeCoreError.deviceUnavailable("rate limited"),
            retryAt: Date().addingTimeInterval(0.2)
        )
        await controller.registerAdapter(adapter)

        await controller.applicationDidEnterForeground()
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await adapter.startCount == 1)

        await adapter.setStartError(nil)
        for _ in 0..<30 {
            if await adapter.startCount >= 2 { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(await adapter.startCount >= 2)
        await controller.applicationDidEnterBackground()
    }

    @Test func foregroundDoesNotRetryAuthenticationFailure() async throws {
        let persistence = try PersistenceController()
        let controller = HomeController(
            persistence: persistence,
            credentialStore: InMemoryCredentialStore(),
            adapterStartRetryInterval: 0.02
        )
        try await controller.start()
        let device = Device(
            id: DeviceID(integrationID: "mock", nativeID: "plug"),
            integrationID: "mock",
            nativeID: "plug",
            name: "Mock plug",
            capabilities: [.power(PowerCapability())]
        )
        let adapter = MockAdapter(device: device)
        await adapter.setStartError(HomeCoreError.authenticationFailed("expired token"), healthState: .needsAuthentication)
        await controller.registerAdapter(adapter)

        await controller.applicationDidEnterForeground()
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(await adapter.startCount == 1)
    }

    @Test func backgroundCancelsPendingAdapterStartRetry() async throws {
        let persistence = try PersistenceController()
        let controller = HomeController(
            persistence: persistence,
            credentialStore: InMemoryCredentialStore(),
            adapterStartRetryInterval: 0.02
        )
        try await controller.start()
        let device = Device(
            id: DeviceID(integrationID: "mock", nativeID: "plug"),
            integrationID: "mock",
            nativeID: "plug",
            name: "Mock plug",
            capabilities: [.power(PowerCapability())]
        )
        let adapter = MockAdapter(device: device)
        await adapter.setStartError(HomeCoreError.deviceUnavailable("network offline"))
        await controller.registerAdapter(adapter)

        await controller.applicationDidEnterForeground()
        await controller.applicationDidEnterBackground()
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(await adapter.startCount == 1)
    }

    @Test func signOutAndRemoveIntegrationClearFacadeAndPersistence() async throws {
        let persistence = try PersistenceController()
        let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())
        try await controller.start()
        let integrationID = IntegrationAdapterFactory.canonicalInstanceID(for: .tapo)
        _ = try await controller.configureIntegration(.tapo)
        let deviceID = DeviceID(integrationID: integrationID, nativeID: "plug")
        let device = Device(
            id: deviceID,
            integrationID: integrationID,
            nativeID: "plug",
            name: "Mock plug",
            capabilities: [.power(PowerCapability())]
        )
        let adapter = MockAdapter(device: device, integrationID: integrationID)
        await controller.registerAdapter(adapter)
        try await adapter.refreshAll()

        for _ in 0..<20 {
            if await controller.device(id: deviceID) != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(await controller.device(id: deviceID) != nil)

        try await controller.signOutIntegration(id: integrationID)
        #expect(await adapter.signOutCount == 1)
        #expect(await controller.integration(id: integrationID)?.health.state == .notConfigured)
        #expect(await controller.adapter(id: integrationID) != nil)

        try await controller.removeIntegration(id: integrationID)
        #expect(await adapter.signOutCount == 2)
        #expect(await controller.integration(id: integrationID) == nil)
        #expect(await controller.adapter(id: integrationID) == nil)
        #expect(await controller.device(id: deviceID) == nil)
        #expect(try await persistence.integrations().isEmpty)
        #expect(try await persistence.device(id: deviceID) == nil)
        let eventKinds = await controller.recentEvents(limit: 50).map(\.kind)
        #expect(eventKinds.contains(.integrationRemoved))
        #expect(eventKinds.contains(.deviceRemoved))
    }

    @Test func roomRenameAndDeletePersistAndUnassignDevices() async throws {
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
        let room = try await controller.createRoom(name: " Kitchen ")
        #expect(room.name == "Kitchen")
        let renamed = try await controller.renameRoom(id: room.id, to: "Utility")
        #expect(renamed.name == "Utility")
        try await controller.assignDevice(deviceID, to: room.id)
        #expect(await controller.device(id: deviceID)?.roomID == room.id)

        try await controller.deleteRoom(id: room.id)
        #expect(await controller.rooms().isEmpty)
        #expect(await controller.device(id: deviceID)?.roomID == nil)
        #expect(try await persistence.rooms().isEmpty)
        #expect(try await persistence.device(id: deviceID)?.roomID == nil)

        var staleDevice = device
        staleDevice.roomID = room.id
        let staleAdapter = MockAdapter(device: staleDevice)
        await controller.registerAdapter(staleAdapter)
        try await staleAdapter.refreshAll()
        for _ in 0..<20 {
            if await controller.device(id: deviceID)?.roomID == nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(await controller.device(id: deviceID)?.roomID == nil)
        #expect(try await persistence.device(id: deviceID)?.roomID == nil)

        let eventKinds = await controller.recentEvents(limit: 50).map(\.kind)
        #expect(eventKinds.contains(.roomAdded))
        #expect(eventKinds.contains(.roomUpdated))
        #expect(eventKinds.contains(.roomRemoved))
    }

    @Test func refreshIntegrationPublishesLoadingStateUntilWorkFinishes() async throws {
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
        let adapter = MockAdapter(device: device, refreshDelayNanos: 150_000_000)
        await controller.registerAdapter(adapter)

        let refreshTask = Task {
            try await controller.refreshIntegration(id: "mock")
        }
        var observedLoading = false
        for _ in 0..<20 {
            if await controller.loadingState().refreshingIntegrationIDs.contains("mock") {
                observedLoading = true
                break
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(observedLoading)
        try await refreshTask.value
        #expect(await controller.loadingState().refreshingIntegrationIDs.isEmpty)
        #expect(await controller.loadingState().isBusy == false)
    }


    @Test func refreshAllRefreshesIndependentIntegrationsInParallel() async throws {
        let persistence = try PersistenceController()
        let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())
        try await controller.start()
        let firstID = IntegrationID(rawValue: "mock-a")
        let secondID = IntegrationID(rawValue: "mock-b")
        let firstDevice = Device(
            id: DeviceID(integrationID: firstID, nativeID: "plug"),
            integrationID: firstID,
            nativeID: "plug",
            name: "First plug",
            capabilities: [.power(PowerCapability())]
        )
        let secondDevice = Device(
            id: DeviceID(integrationID: secondID, nativeID: "plug"),
            integrationID: secondID,
            nativeID: "plug",
            name: "Second plug",
            capabilities: [.power(PowerCapability())]
        )
        await controller.registerAdapter(MockAdapter(device: firstDevice, integrationID: firstID, refreshDelayNanos: 150_000_000))
        await controller.registerAdapter(MockAdapter(device: secondDevice, integrationID: secondID, refreshDelayNanos: 150_000_000))

        let refreshTask = Task { await controller.refreshAll() }
        var observedParallelLoading = false
        for _ in 0..<50 {
            let refreshing = await controller.loadingState().refreshingIntegrationIDs
            if refreshing.contains(firstID), refreshing.contains(secondID) {
                observedParallelLoading = true
                break
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }

        #expect(observedParallelLoading)
        await refreshTask.value
        #expect(await controller.loadingState().refreshingIntegrationIDs.isEmpty)
    }

    @Test func refreshFailureDiagnosticRedactsSensitiveErrorTextBeforePersistence() async throws {
        let persistence = try PersistenceController()
        let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())
        try await controller.start()
        let integrationID = IntegrationID(rawValue: "mock-sensitive")
        let deviceID = DeviceID(integrationID: integrationID, nativeID: "plug")
        let device = Device(
            id: deviceID,
            integrationID: integrationID,
            nativeID: "plug",
            name: "Sensitive mock plug",
            capabilities: [.power(PowerCapability())]
        )
        let adapter = MockAdapter(device: device, integrationID: integrationID)
        await controller.registerAdapter(adapter)
        let secret = "raw-refresh-token-secret"
        await adapter.setRefreshError(HomeCoreError.network(#"cloud failed with {"access_token":"\#(secret)","device_password":"device-secret"} username=real.user@example.com"#))

        await controller.refreshAll()

        let diagnostic = await controller.recentEvents(limit: 20).first { $0.kind == .diagnostic && $0.summary == "Refresh failed" }
        let errorText = try #require(diagnostic?.payload["error"]?.stringValue)
        #expect(!errorText.contains(secret))
        #expect(!errorText.contains("device-secret"))
        #expect(!errorText.contains("real.user@example.com"))
        #expect(errorText.contains(#""access_token":"<redacted>""#))
        #expect(errorText.contains(#""device_password":"<redacted>""#))
    }

    @Test func overlappingRefreshesKeepIntegrationLoadingUntilLastFinishes() async throws {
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
        let adapter = MockAdapter(device: device, refreshDelayNanos: 250_000_000, subsequentRefreshDelayNanos: 20_000_000)
        await controller.registerAdapter(adapter)
        await adapter.holdFirstRefreshForTest()

        let firstRefresh = Task { try await controller.refreshIntegration(id: "mock") }
        var observedLoading = false
        for _ in 0..<20 {
            if await controller.loadingState().refreshingIntegrationIDs.contains("mock") {
                observedLoading = true
                break
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(observedLoading)
        for _ in 0..<100 {
            if await adapter.refreshCallCount() == 1 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(await adapter.refreshCallCount() == 1)

        let secondRefresh = Task { try await controller.refreshIntegration(id: "mock") }
        try await secondRefresh.value
        #expect(await controller.loadingState().refreshingIntegrationIDs.contains("mock"))
        await adapter.releaseFirstRefreshForTest()
        try await firstRefresh.value
        #expect(await controller.loadingState().refreshingIntegrationIDs.isEmpty)
    }

    @Test func overlappingCommandsKeepDeviceExecutingUntilLastFinishes() async throws {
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
        let adapter = MockAdapter(device: device, executionDelayNanos: 250_000_000, subsequentExecutionDelayNanos: 20_000_000)
        await controller.registerAdapter(adapter)
        try await adapter.refreshAll()
        for _ in 0..<20 {
            if await controller.device(id: deviceID) != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        await adapter.holdFirstExecutionForTest()
        let firstCommand = Task { try await controller.execute(.setPower(true), on: deviceID) }
        var observedExecuting = false
        for _ in 0..<20 {
            if await controller.loadingState().executingDeviceIDs.contains(deviceID) {
                observedExecuting = true
                break
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(observedExecuting)
        for _ in 0..<100 {
            if await adapter.executionCallCount() == 1 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(await adapter.executionCallCount() == 1)

        let secondCommand = Task { try await controller.execute(.setPower(false), on: deviceID) }
        _ = try await secondCommand.value
        #expect(await controller.loadingState().executingDeviceIDs.contains(deviceID))
        await adapter.releaseFirstExecutionForTest()
        _ = try await firstCommand.value
        #expect(await controller.loadingState().executingDeviceIDs.isEmpty)
    }

    @Test func adapterEventsAfterIntegrationRemovalDoNotRestoreDevices() async throws {
        let persistence = try PersistenceController()
        let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())
        try await controller.start()
        let integrationID = IntegrationAdapterFactory.canonicalInstanceID(for: .tapo)
        _ = try await controller.configureIntegration(.tapo)
        let deviceID = DeviceID(integrationID: integrationID, nativeID: "plug")
        let device = Device(
            id: deviceID,
            integrationID: integrationID,
            nativeID: "plug",
            name: "Mock plug",
            capabilities: [.power(PowerCapability())]
        )
        let adapter = MockAdapter(device: device, integrationID: integrationID)
        await controller.registerAdapter(adapter)
        try await adapter.refreshAll()

        for _ in 0..<20 {
            if await controller.device(id: deviceID) != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try await controller.removeIntegration(id: integrationID)
        try await adapter.refreshAll()
        try await Task.sleep(nanoseconds: 100_000_000)

        #expect(await controller.device(id: deviceID) == nil)
        #expect(try await persistence.device(id: deviceID) == nil)
    }


    @Test func unchangedPolledStateDoesNotPersistDevicesOrActivityEvents() async throws {
        let (persistence, recorder) = try makeRecordedPersistence()
        let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())
        try await controller.start()
        let baseDate = Date(timeIntervalSince1970: 1_000)
        let deviceID = DeviceID(integrationID: "mock", nativeID: "plug")
        let device = Device(
            id: deviceID,
            integrationID: "mock",
            nativeID: "plug",
            name: "Mock plug",
            capabilities: [.power(PowerCapability())],
            state: DeviceState(values: [.power: .bool(true)], updatedAt: baseDate)
        )
        let adapter = MockAdapter(device: device)
        await controller.registerAdapter(adapter)
        try await adapter.refreshAll()

        for _ in 0..<20 {
            if try await persistence.device(id: deviceID) != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(try await persistence.device(id: deviceID)?.state.updatedAt == baseDate)
        #expect(recorder.count(containing: "INSERT INTO devices") == 1)
        let initialEventCount = try await initialActivityCount(in: persistence)
        recorder.reset()

        for step in 1...3 {
            var polled = device
            polled.state.updatedAt = baseDate.addingTimeInterval(TimeInterval(step))
            await adapter.replaceDevice(polled)
            try await adapter.refreshAll()
            for _ in 0..<20 {
                if await controller.device(id: deviceID)?.state.updatedAt == polled.state.updatedAt { break }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        try await Task.sleep(nanoseconds: 100_000_000)

        #expect(await controller.device(id: deviceID)?.state.updatedAt == baseDate.addingTimeInterval(3))
        #expect(try await persistence.device(id: deviceID)?.state.updatedAt == baseDate)
        #expect(recorder.count(containing: "INSERT INTO devices") == 0)
        #expect(try await persistence.eventCount() == initialEventCount)
    }

    @Test func changedDeviceStatePersistsOnceAndPublishesLiveOnlyEvent() async throws {
        let (persistence, recorder) = try makeRecordedPersistence()
        let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())
        try await controller.start()
        let baseDate = Date(timeIntervalSince1970: 1_000)
        let deviceID = DeviceID(integrationID: "mock", nativeID: "plug")
        let device = Device(
            id: deviceID,
            integrationID: "mock",
            nativeID: "plug",
            name: "Mock plug",
            capabilities: [.power(PowerCapability())],
            state: DeviceState(values: [.power: .bool(true)], updatedAt: baseDate)
        )
        let adapter = MockAdapter(device: device)
        let stream = await controller.eventStream()
        var iterator = stream.makeAsyncIterator()
        await controller.registerAdapter(adapter)
        try await adapter.refreshAll()

        var initialEvent: HomeEvent?
        while initialEvent == nil {
            guard let event = await iterator.next() else { break }
            if event.kind == .deviceAdded {
                initialEvent = event
            }
        }
        // A device the controller has never seen is announced as added (and kept in history).
        #expect(initialEvent?.kind == .deviceAdded)
        #expect(initialEvent?.summary == "New device added: Mock plug")
        #expect(recorder.count(containing: "INSERT INTO devices") == 1)
        let initialEventCount = try await initialActivityCount(in: persistence)
        recorder.reset()

        var changed = device
        changed.state[.power] = .bool(false)
        changed.state.updatedAt = baseDate.addingTimeInterval(10)
        await adapter.publishDeviceState(changed)
        var stateEvent: HomeEvent?
        while stateEvent == nil {
            guard let event = await iterator.next() else { break }
            if event.kind == .deviceStateChanged {
                stateEvent = event
            }
        }

        #expect(stateEvent?.kind == .deviceStateChanged)
        #expect(stateEvent?.deviceID == deviceID)
        #expect(recorder.count(containing: "INSERT INTO devices") == 1)
        #expect(try await persistence.device(id: deviceID)?.state[.power]?.boolValue == false)
        #expect(try await persistence.device(id: deviceID)?.state.updatedAt == changed.state.updatedAt)
        #expect(try await persistence.eventCount() == initialEventCount)
    }

    private func initialActivityCount(in persistence: PersistenceController) async throws -> Int {
        for _ in 0..<50 {
            let count = try await persistence.eventCount()
            if count > 0 { return count }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return try await persistence.eventCount()
    }

    private func makeRecordedPersistence() throws -> (PersistenceController, SQLStatementRecorder) {
        let recorder = SQLStatementRecorder()
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            db.trace { event in
                recorder.record(event.description)
            }
        }
        return (try PersistenceController(configuration: configuration), recorder)
    }

}
