import Foundation

public actor HomeController {
    private let persistence: PersistenceController
    private let credentialStore: any CredentialStore
    private let eventBus: HomeEventBus
    private var adapters: [IntegrationID: any IntegrationAdapter] = [:]
    private var adapterTasks: [IntegrationID: [Task<Void, Never>]] = [:]
    private var integrationCache: [IntegrationID: IntegrationInstance] = [:]
    private var deviceCache: [DeviceID: Device] = [:]
    private var healthCache: [IntegrationID: AdapterHealth] = [:]
    private var homeCache: [HomeID: Home] = [:]
    private var roomCache: [RoomID: Room] = [:]
    private var isStarted = false

    public init(persistence: PersistenceController, credentialStore: any CredentialStore, eventBus: HomeEventBus = HomeEventBus()) {
        self.persistence = persistence
        self.credentialStore = credentialStore
        self.eventBus = eventBus
    }

    public static func defaultDatabasePath() -> String {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return baseURL.appendingPathComponent("HOMEos", isDirectory: true).appendingPathComponent("homeos.sqlite").path
    }

    public static func makeDefault(databasePath: String? = nil) async throws -> HomeController {
        let persistence = try PersistenceController(path: databasePath ?? defaultDatabasePath())
        #if canImport(Security)
        let credentials: any CredentialStore = KeychainCredentialStore()
        #else
        let credentials: any CredentialStore = InMemoryCredentialStore()
        #endif
        return HomeController(persistence: persistence, credentialStore: credentials)
    }

    public func start() async throws {
        guard !isStarted else { return }
        isStarted = true

        let homes = try await persistence.homes()
        if homes.isEmpty {
            let defaultHome = Home(name: "Home")
            try await persistence.saveHome(defaultHome)
            homeCache[defaultHome.id] = defaultHome
        } else {
            homeCache = Dictionary(uniqueKeysWithValues: homes.map { ($0.id, $0) })
        }

        roomCache = Dictionary(uniqueKeysWithValues: try await persistence.rooms().map { ($0.id, $0) })
        let integrations = try await persistence.integrations()
        integrationCache = Dictionary(uniqueKeysWithValues: integrations.map { ($0.id, $0) })
        for integration in integrations where integration.isEnabled {
            guard adapters[integration.id] == nil else { continue }
            do {
                let adapter = try IntegrationAdapterFactory.makeAdapter(for: integration, credentialStore: credentialStore)
                await registerAdapter(adapter)
            } catch {
                await eventBus.publish(HomeEvent(kind: .diagnostic, integrationID: integration.id, summary: "Integration could not be restored", payload: ["error": .string(String(describing: error))]))
            }
        }
        let cachedDevices = try await persistence.devices()
        deviceCache = Dictionary(uniqueKeysWithValues: cachedDevices.map { ($0.id, $0) })
    }

    public func stop() async {
        isStarted = false
        for adapter in adapters.values {
            await adapter.stop()
        }
        for tasks in adapterTasks.values {
            for task in tasks {
                task.cancel()
            }
        }
        adapterTasks.removeAll()
    }

    public func registerAdapter(_ adapter: any IntegrationAdapter, startObserving: Bool = true) async {
        adapters[adapter.integrationID] = adapter
        if startObserving {
            observeAdapter(adapter)
        }
    }

    public func unregisterAdapter(_ integrationID: IntegrationID) async {
        if let tasks = adapterTasks.removeValue(forKey: integrationID) {
            for task in tasks {
                task.cancel()
            }
        }
        if let adapter = adapters.removeValue(forKey: integrationID) {
            await adapter.stop()
        }
    }

    private func observeAdapter(_ adapter: any IntegrationAdapter) {
        if let tasks = adapterTasks.removeValue(forKey: adapter.integrationID) {
            for task in tasks {
                task.cancel()
            }
        }
        let eventTask = Task { [weak self] in
            guard let self else { return }
            for await event in adapter.eventStream() {
                await self.handleAdapterEvent(event, integrationID: adapter.integrationID)
            }
        }
        let healthTask = Task { [weak self] in
            guard let self else { return }
            for await health in adapter.healthStream() {
                await self.handleAdapterHealth(health, integrationID: adapter.integrationID)
            }
        }
        adapterTasks[adapter.integrationID] = [eventTask, healthTask]
    }

    private func handleAdapterEvent(_ event: AdapterEvent, integrationID: IntegrationID) async {
        switch event {
        case .devicesChanged(let devices):
            let receivedIDs = Set(devices.map { $0.id })
            for missingID in Array(deviceCache.keys) where deviceCache[missingID]?.integrationID == integrationID && !receivedIDs.contains(missingID) {
                guard var missing = deviceCache[missingID], !missing.state.isStale || missing.state.isReachable else { continue }
                missing.state.isReachable = false
                missing.state.isStale = true
                deviceCache[missingID] = missing
                try? await persistence.saveDevice(missing)
                await eventBus.publish(HomeEvent(kind: .deviceStateChanged, integrationID: integrationID, deviceID: missingID, summary: "Device missing from refresh: \(missing.name)"))
            }
            for eventDevice in devices {
                var device = eventDevice
                if let existingRoomID = deviceCache[device.id]?.roomID {
                    device.roomID = existingRoomID
                }
                deviceCache[device.id] = device
                try? await persistence.saveDevice(device)
                await eventBus.publish(HomeEvent(kind: .deviceUpdated, integrationID: integrationID, deviceID: device.id, summary: "Device updated: \(device.name)"))
            }
        case .deviceStateChanged(let eventDevice):
            var device = eventDevice
            if let existingRoomID = deviceCache[device.id]?.roomID {
                device.roomID = existingRoomID
            }
            deviceCache[device.id] = device
            try? await persistence.saveDevice(device)
            await eventBus.publish(HomeEvent(kind: .deviceStateChanged, integrationID: integrationID, deviceID: device.id, summary: "State changed: \(device.name)"))
        case .homeEvent(let event):
            try? await persistence.appendEvent(event)
            await eventBus.publish(event)
        }
    }

    private func handleAdapterHealth(_ health: AdapterHealth, integrationID: IntegrationID) async {
        healthCache[integrationID] = health
        if var integration = integrationCache[integrationID] {
            integration.health = health
            integration.updatedAt = Date()
            integrationCache[integrationID] = integration
            try? await persistence.saveIntegration(integration)
        }
        await eventBus.publish(HomeEvent(kind: .adapterHealthChanged, integrationID: integrationID, summary: "Adapter \(integrationID.rawValue) is \(health.state.rawValue)", payload: [
            "state": .string(health.state.rawValue),
            "message": health.message.map(StateValue.string) ?? .null
        ]))
    }

    public func homes() -> [Home] {
        Array(homeCache.values).sorted { $0.name < $1.name }
    }

    public func rooms() -> [Room] {
        Array(roomCache.values).sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
    }

    public func devices() -> [Device] {
        Array(deviceCache.values).sorted { $0.name < $1.name }
    }

    public func devices(in roomID: RoomID) -> [Device] {
        devices().filter { $0.roomID == roomID }
    }

    public func device(id: DeviceID) -> Device? {
        deviceCache[id]
    }

    public func adapterHealth() -> [IntegrationID: AdapterHealth] {
        healthCache
    }

    public func integrations() -> [IntegrationInstance] {
        integrationCache.values.sorted { $0.displayName < $1.displayName }
    }

    public func integration(id: IntegrationID) -> IntegrationInstance? {
        integrationCache[id]
    }

    public func adapter(id: IntegrationID) -> (any IntegrationAdapter)? {
        adapters[id]
    }

    @discardableResult
    public func configureIntegration(_ kind: IntegrationKind, displayName: String? = nil, config: [String: String] = [:]) async throws -> any IntegrationAdapter {
        let instance = IntegrationAdapterFactory.makeInstance(kind: kind, displayName: displayName, config: config)
        let adapter = try IntegrationAdapterFactory.makeAdapter(for: instance, credentialStore: credentialStore)
        if adapters[instance.id] != nil {
            await unregisterAdapter(instance.id)
        }
        integrationCache[instance.id] = instance
        try await persistence.saveIntegration(instance)
        await registerAdapter(adapter)
        return adapter
    }

    public func eventStream() async -> AsyncStream<HomeEvent> {
        await eventBus.stream()
    }

    public func execute(_ command: DeviceCommand, on deviceID: DeviceID) async throws -> CommandResult {
        guard let device = deviceCache[deviceID] else {
            throw HomeCoreError.deviceUnavailable("Unknown device \(deviceID.rawValue)")
        }
        try device.validate(command)
        guard let adapter = adapters[device.integrationID] else {
            throw HomeCoreError.notConfigured("No adapter registered for \(device.integrationID.rawValue)")
        }

        do {
            let result = try await adapter.execute(command, on: deviceID)
            try? await persistence.saveCommandResult(result)
            await eventBus.publish(HomeEvent(kind: result.status == .rejected ? .commandFailed : .commandCompleted, integrationID: device.integrationID, deviceID: deviceID, summary: result.message ?? "Command \(result.status.rawValue)"))
            return result
        } catch {
            await eventBus.publish(HomeEvent(kind: .commandFailed, integrationID: device.integrationID, deviceID: deviceID, summary: "Command failed", payload: ["error": .string(String(describing: error))]))
            throw error
        }
    }

    public func refreshAll() async {
        for adapter in adapters.values {
            do {
                try await adapter.refreshAll()
            } catch {
                await eventBus.publish(HomeEvent(kind: .diagnostic, integrationID: adapter.integrationID, summary: "Refresh failed", payload: ["error": .string(String(describing: error))]))
            }
        }
    }

    public func refreshIntegration(id: IntegrationID) async throws {
        guard let adapter = adapters[id] else {
            throw HomeCoreError.notConfigured("No adapter registered for \(id.rawValue)")
        }
        try await adapter.refreshAll()
    }

    public func applicationDidEnterForeground() async {
        for id in deviceCache.keys {
            deviceCache[id]?.state.isStale = true
        }
        for adapter in adapters.values {
            try? await adapter.start()
        }
        await refreshAll()
    }

    public func applicationDidEnterBackground() async {
        for adapter in adapters.values {
            await adapter.stop()
        }
    }

    public func recentEvents(limit: Int = 100) async -> [HomeEvent] {
        if let events = try? await persistence.recentEvents(limit: limit) {
            return events
        }
        return await eventBus.recentEvents(limit: limit)
    }

    public func createRoom(name: String, sortOrder: Int = 0) async throws -> Room {
        guard let home = homes().first else {
            throw HomeCoreError.persistence("No home exists")
        }
        let room = Room(homeID: home.id, name: name, sortOrder: sortOrder)
        try await persistence.saveRoom(room)
        roomCache[room.id] = room
        return room
    }

    public func assignDevice(_ deviceID: DeviceID, to roomID: RoomID?) async throws {
        guard var device = deviceCache[deviceID] else {
            throw HomeCoreError.deviceUnavailable("Unknown device \(deviceID.rawValue)")
        }
        device.roomID = roomID
        deviceCache[deviceID] = device
        try await persistence.saveDevice(device)
    }
}
