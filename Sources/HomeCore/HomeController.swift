import Foundation

public actor HomeController {
    private let persistence: PersistenceController
    private let credentialStore: any CredentialStore
    private let eventBus: HomeEventBus
    private var adapters: [IntegrationID: any IntegrationAdapter] = [:]
    private var adapterTasks: [IntegrationID: [Task<Void, Never>]] = [:]
    private var adapterGenerations: [IntegrationID: UInt64] = [:]
    private var integrationCache: [IntegrationID: IntegrationInstance] = [:]
    private var deviceCache: [DeviceID: Device] = [:]
    private var healthCache: [IntegrationID: AdapterHealth] = [:]
    private var homeCache: [HomeID: Home] = [:]
    private var roomCache: [RoomID: Room] = [:]
    private var currentLoadingState = LoadingState()
    private var refreshingOperationCounts: [IntegrationID: Int] = [:]
    private var executingOperationCounts: [DeviceID: Int] = [:]
    private var removingIntegrationIDs: Set<IntegrationID> = []
    private var isStarted = false
    private var isInForeground = false
    private var adapterStartRetryTasks: [IntegrationID: Task<Void, Never>] = [:]
    private let adapterStartRetryInterval: TimeInterval

    public init(persistence: PersistenceController, credentialStore: any CredentialStore, eventBus: HomeEventBus = HomeEventBus()) {
        self.init(persistence: persistence, credentialStore: credentialStore, eventBus: eventBus, adapterStartRetryInterval: 30)
    }

    init(persistence: PersistenceController, credentialStore: any CredentialStore, eventBus: HomeEventBus = HomeEventBus(), adapterStartRetryInterval: TimeInterval) {
        self.persistence = persistence
        self.credentialStore = credentialStore
        self.eventBus = eventBus
        self.adapterStartRetryInterval = adapterStartRetryInterval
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
        let cachedDevices = try await persistence.devices()
        deviceCache = Dictionary(uniqueKeysWithValues: cachedDevices.map { ($0.id, $0) })
        for integration in integrations where integration.isEnabled {
            guard adapters[integration.id] == nil else { continue }
            do {
                let adapter = try IntegrationAdapterFactory.makeAdapter(for: integration, credentialStore: credentialStore)
                if let tapo = adapter as? TapoAdapter {
                    await tapo.rememberDevices(cachedDevices.filter { $0.integrationID == integration.id })
                }
                await registerAdapter(adapter)
            } catch {
                await publish(HomeEvent(kind: .diagnostic, integrationID: integration.id, summary: "Integration could not be restored", payload: ["error": .string(SensitiveTextSanitizer.sanitize(String(describing: error)))]))
            }
        }
    }

    public func stop() async {
        isStarted = false
        isInForeground = false
        cancelAdapterStartRetries()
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
        invalidateAdapterGeneration(adapter.integrationID)
        if let previous = adapters[adapter.integrationID] {
            await previous.stop()
        }
        adapters[adapter.integrationID] = adapter
        if startObserving {
            observeAdapter(adapter)
        }
    }

    public func unregisterAdapter(_ integrationID: IntegrationID) async {
        invalidateAdapterGeneration(integrationID)
        if let adapter = adapters.removeValue(forKey: integrationID) {
            await adapter.stop()
        }
    }

    private func invalidateAdapterGeneration(_ integrationID: IntegrationID) {
        adapterGenerations[integrationID, default: 0] &+= 1
        if let retryTask = adapterStartRetryTasks.removeValue(forKey: integrationID) {
            retryTask.cancel()
        }
        if let tasks = adapterTasks.removeValue(forKey: integrationID) {
            for task in tasks {
                task.cancel()
            }
        }
    }

    private func adapterGenerationIsCurrent(_ integrationID: IntegrationID, generation: UInt64) -> Bool {
        !removingIntegrationIDs.contains(integrationID) && adapterGenerations[integrationID, default: 0] == generation
    }

    private func observeAdapter(_ adapter: any IntegrationAdapter) {
        // `registerAdapter` already bumped the generation and cancelled the
        // previous listener tasks. A second bump here dropped in-flight events
        // that belonged to this registration.
        let generation = adapterGenerations[adapter.integrationID, default: 0]
        // Subscribe before returning: creating the streams inside the tasks let
        // an adapter publish (e.g. a refresh right after registration) before
        // anyone was listening, and that event was lost.
        let events = adapter.eventStream()
        let healthUpdates = adapter.healthStream()
        let eventTask = Task { [weak self] in
            guard let self else { return }
            for await event in events {
                await self.handleAdapterEvent(event, integrationID: adapter.integrationID, generation: generation)
            }
        }
        let healthTask = Task { [weak self] in
            guard let self else { return }
            for await health in healthUpdates {
                await self.handleAdapterHealth(health, integrationID: adapter.integrationID, generation: generation)
            }
        }
        adapterTasks[adapter.integrationID] = [eventTask, healthTask]
    }

    func publish(_ event: HomeEvent) async {
        if event.kind != .deviceUpdated && event.kind != .deviceStateChanged && event.kind != .loadingStateChanged {
            try? await persistence.appendEvent(event)
        }
        await eventBus.publish(event)
    }

    private func publishLoadingState() async {
        await publish(HomeEvent(kind: .loadingStateChanged, summary: currentLoadingState.isBusy ? "Backend work in progress" : "Backend work finished", payload: [
            "isBusy": .bool(currentLoadingState.isBusy),
            "refreshingIntegrationIDs": .string(currentLoadingState.refreshingIntegrationIDs.map(\.rawValue).sorted().joined(separator: ",")),
            "executingDeviceIDs": .string(currentLoadingState.executingDeviceIDs.map(\.rawValue).sorted().joined(separator: ","))
        ]))
    }

    private func setRefreshing(_ integrationID: IntegrationID, _ active: Bool) async {
        if active {
            refreshingOperationCounts[integrationID, default: 0] += 1
            currentLoadingState.refreshingIntegrationIDs.insert(integrationID)
        } else {
            let count = refreshingOperationCounts[integrationID, default: 0]
            guard count > 0 else { return }
            if count == 1 {
                refreshingOperationCounts.removeValue(forKey: integrationID)
                currentLoadingState.refreshingIntegrationIDs.remove(integrationID)
            } else {
                refreshingOperationCounts[integrationID] = count - 1
            }
        }
        await publishLoadingState()
    }

    private func setExecuting(_ deviceID: DeviceID, _ active: Bool) async {
        if active {
            executingOperationCounts[deviceID, default: 0] += 1
            currentLoadingState.executingDeviceIDs.insert(deviceID)
        } else {
            let count = executingOperationCounts[deviceID, default: 0]
            guard count > 0 else { return }
            if count == 1 {
                executingOperationCounts.removeValue(forKey: deviceID)
                currentLoadingState.executingDeviceIDs.remove(deviceID)
            } else {
                executingOperationCounts[deviceID] = count - 1
            }
        }
        await publishLoadingState()
    }

    private func reconciledWithLocalState(_ eventDevice: Device) -> Device {
        var device = eventDevice
        if let existing = deviceCache[device.id] {
            device.roomID = existing.roomID
        }
        if let roomID = device.roomID, roomCache[roomID] == nil {
            device.roomID = nil
        }
        return device
    }

    private func semanticallyEquivalent(_ lhs: Device, _ rhs: Device) -> Bool {
        var left = lhs
        var right = rhs
        left.state.updatedAt = .distantPast
        right.state.updatedAt = .distantPast
        // Observation time is freshness metadata, not a value change: it must
        // not trigger persistence writes or activity events.
        left.state.observedAt = nil
        right.state.observedAt = nil
        return left == right
    }

    private func handleAdapterEvent(_ event: AdapterEvent, integrationID: IntegrationID, generation: UInt64) async {
        guard adapterGenerationIsCurrent(integrationID, generation: generation) else { return }
        switch event {
        case .devicesChanged(let devices):
            let receivedIDs = Set(devices.map { $0.id })
            for missingID in Array(deviceCache.keys) where deviceCache[missingID]?.integrationID == integrationID && !receivedIDs.contains(missingID) {
                guard var missing = deviceCache[missingID], !missing.state.isStale || missing.state.isReachable else { continue }
                missing.state.isReachable = false
                missing.state.isStale = true
                deviceCache[missingID] = missing
                try? await persistence.saveDevice(missing)
                guard adapterGenerationIsCurrent(integrationID, generation: generation) else { return }
                await publish(HomeEvent(kind: .deviceStateChanged, integrationID: integrationID, deviceID: missingID, summary: "Device missing from refresh: \(missing.name)"))
            }
            for eventDevice in devices {
                let device = reconciledWithLocalState(eventDevice)
                let existing = deviceCache[device.id]
                let changed = existing.map { !semanticallyEquivalent($0, device) } ?? true
                deviceCache[device.id] = device
                if changed {
                    try? await persistence.saveDevice(device)
                }
                guard adapterGenerationIsCurrent(integrationID, generation: generation) else { return }
                if existing == nil {
                    // The cache is seeded from persistence, so only a device never seen before lands here.
                    await publish(HomeEvent(kind: .deviceAdded, integrationID: integrationID, deviceID: device.id, summary: "New device added: \(device.name)"))
                } else if changed {
                    await publish(HomeEvent(kind: .deviceUpdated, integrationID: integrationID, deviceID: device.id, summary: "Device updated: \(device.name)"))
                }
            }
        case .deviceStateChanged(let eventDevice):
            let device = reconciledWithLocalState(eventDevice)
            let existing = deviceCache[device.id]
            let changed = existing.map { !semanticallyEquivalent($0, device) } ?? true
            deviceCache[device.id] = device
            if changed {
                try? await persistence.saveDevice(device)
            }
            guard adapterGenerationIsCurrent(integrationID, generation: generation) else { return }
            if changed {
                await publish(HomeEvent(kind: .deviceStateChanged, integrationID: integrationID, deviceID: device.id, summary: "State changed: \(device.name)"))
            }
        case .tapoDiscoveryHosts(let hosts):
            guard var integration = integrationCache[integrationID], integration.kind == .tapo else { return }
            let value = hosts.joined(separator: ",")
            guard integration.config["tapoDiscoveryHosts"] != value else { return }
            integration.config["tapoDiscoveryHosts"] = value
            integrationCache[integrationID] = integration
            try? await persistence.saveIntegration(integration)
        case .homeEvent(let event):
            await publish(event)
        }
    }

    private func handleAdapterHealth(_ health: AdapterHealth, integrationID: IntegrationID, generation: UInt64) async {
        guard adapterGenerationIsCurrent(integrationID, generation: generation) else { return }
        let previousHealth = healthCache[integrationID]
        let healthChanged = previousHealth.map { !semanticallyEquivalent($0, health) } ?? true
        healthCache[integrationID] = health
        if var integration = integrationCache[integrationID] {
            integration.health = health
            integration.updatedAt = Date()
            integrationCache[integrationID] = integration
            if healthChanged {
                try? await persistence.saveIntegration(integration)
            }
        }
        guard healthChanged, adapterGenerationIsCurrent(integrationID, generation: generation) else { return }
        await publish(HomeEvent(kind: .adapterHealthChanged, integrationID: integrationID, summary: "Adapter \(integrationID.rawValue) is \(health.state.rawValue)", payload: [
            "state": .string(health.state.rawValue),
            "message": health.message.map(StateValue.string) ?? .null
        ]))
    }

    private func semanticallyEquivalent(_ lhs: AdapterHealth, _ rhs: AdapterHealth) -> Bool {
        lhs.state == rhs.state
            && lhs.message == rhs.message
            && lhs.tapoDiscoveryIssues == rhs.tapoDiscoveryIssues
            && (lhs.retryAt != nil) == (rhs.retryAt != nil)
            && Set(lhs.affectedCapabilities) == Set(rhs.affectedCapabilities)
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

    public func loadingState() -> LoadingState {
        currentLoadingState
    }

    @discardableResult
    public func configureIntegration(_ kind: IntegrationKind, displayName: String? = nil, config: [String: String] = [:]) async throws -> any IntegrationAdapter {
        let instance = IntegrationAdapterFactory.makeInstance(kind: kind, displayName: displayName, config: config)
        let adapter = try IntegrationAdapterFactory.makeAdapter(for: instance, credentialStore: credentialStore)
        let replacing = adapters[instance.id] != nil || integrationCache[instance.id] != nil
        if adapters[instance.id] != nil {
            await unregisterAdapter(instance.id)
        }
        integrationCache[instance.id] = instance
        try await persistence.saveIntegration(instance)
        await registerAdapter(adapter)
        await publish(HomeEvent(kind: replacing ? .integrationUpdated : .integrationAdded, integrationID: instance.id, summary: replacing ? "Integration reconfigured: \(instance.displayName)" : "Integration added: \(instance.displayName)"))
        return adapter
    }

    public func signOutIntegration(id: IntegrationID) async throws {
        guard var integration = integrationCache[id] else {
            throw HomeCoreError.notConfigured("Unknown integration \(id.rawValue)")
        }
        guard let adapter = adapters[id] else {
            throw HomeCoreError.notConfigured("No adapter registered for \(id.rawValue)")
        }
        guard let signingOutAdapter = adapter as? any SigningOutAdapter else {
            throw HomeCoreError.unsupported("Integration \(id.rawValue) does not support sign-out")
        }
        var signOutError: Error?
        do {
            try await signingOutAdapter.signOut()
        } catch {
            signOutError = error
        }
        // Never report a clean sign-out when the adapter could not remove its
        // stored session. The integration keeps its health so the user sees
        // the failure truthfully and can retry.
        if let signOutError {
            integration.health = AdapterHealth(state: .degraded, message: "Sign-out didn’t finish. The stored session may still be present.")
            integration.updatedAt = Date()
            integrationCache[id] = integration
            try await persistence.saveIntegration(integration)
            await publish(HomeEvent(kind: .integrationUpdated, integrationID: id, summary: "Sign-out failed: \(integration.displayName)"))
            throw signOutError
        }
        integration.health = .notConfigured
        integration.updatedAt = Date()
        integrationCache[id] = integration
        try await persistence.saveIntegration(integration)
        // Purge cached Ring snapshots/recordings/history when their account is
        // gone so no stale media survives sign-out.
        if adapter.kind == .ring {
            for (deviceID, cachedDevice) in deviceCache where cachedDevice.integrationID == id {
                deviceCache.removeValue(forKey: deviceID)
            }
        }
        await publish(HomeEvent(kind: .integrationUpdated, integrationID: id, summary: "Integration signed out: \(integration.displayName)"))
    }

    public func removeIntegration(id: IntegrationID, signOutFirst: Bool = true) async throws {
        guard let integration = integrationCache[id] else {
            throw HomeCoreError.notConfigured("Unknown integration \(id.rawValue)")
        }
        removingIntegrationIDs.insert(id)
        defer { removingIntegrationIDs.remove(id) }
        if signOutFirst, let signingOutAdapter = adapters[id] as? any SigningOutAdapter {
            do {
                try await signingOutAdapter.signOut()
            } catch {
                await publish(HomeEvent(kind: .diagnostic, integrationID: id, summary: "Remote sign-out failed; local integration removal continued", payload: ["error": .string(SensitiveTextSanitizer.sanitize(String(describing: error)))]))
            }
        }
        let removedDevices = deviceCache.values.filter { $0.integrationID == id }
        try await persistence.deleteIntegrationAndDevices(id: id)
        await unregisterAdapter(id)
        integrationCache.removeValue(forKey: id)
        healthCache.removeValue(forKey: id)

        for device in removedDevices {
            deviceCache.removeValue(forKey: device.id)
            await publish(HomeEvent(kind: .deviceRemoved, integrationID: id, deviceID: device.id, summary: "Device removed with integration: \(device.name)"))
        }
        await publish(HomeEvent(kind: .integrationRemoved, integrationID: id, summary: "Integration removed: \(integration.displayName)"))
    }

    /// Returns non-secret AI provider settings plus credential-occupancy
    /// booleans. API key bytes are deliberately never exposed through this
    /// snapshot; they remain inside `CredentialStore` until provider construction.
    private func storedAIProviderSettings() async throws -> AIProviderSettings {
        let values = try await persistence.settings(forKeys: [
            AISettingsKeys.provider,
            AISettingsKeys.openAIModel,
            AISettingsKeys.openAIEndpoint,
            AISettingsKeys.anthropicModel
        ])
        return AIProviderSettings(
            providerKind: values[AISettingsKeys.provider].flatMap { AIProviderKind(rawValue: $0) },
            openAIModel: values[AISettingsKeys.openAIModel],
            openAIEndpoint: values[AISettingsKeys.openAIEndpoint],
            anthropicModel: values[AISettingsKeys.anthropicModel]
        ).normalized
    }

    public func aiProviderConfiguration() async throws -> AIProviderConfiguration {
        let settings = try await storedAIProviderSettings()
        return AIProviderConfiguration(
            settings: settings,
            hasOpenAIAPIKey: AIProviderConfigurationSupport.string(
                fromSecretData: try await credentialStore.secret(for: AICredentialKeys.openAIAPIKey)
            ) != nil,
            hasAnthropicAPIKey: AIProviderConfigurationSupport.string(
                fromSecretData: try await credentialStore.secret(for: AICredentialKeys.anthropicAPIKey)
            ) != nil
        )
    }

    /// Replaces the non-secret AI provider settings after input validation.
    /// Blank model/endpoint values mean “use the provider default”. Custom
    /// endpoints are validated before persistence and remain HTTPS-only.
    public func updateAIProviderSettings(_ settings: AIProviderSettings) async throws {
        let normalized = settings.normalized
        if normalized.openAIEndpoint != nil {
            do {
                _ = try AIProviderConfigurationSupport.endpointURL(
                    from: normalized.openAIEndpoint,
                    default: AIProviderConfiguration.defaultOpenAIEndpoint
                )
            } catch let error as AIProviderConfigurationError {
                guard case .invalidEndpoint(let message) = error else {
                    throw HomeCoreError.commandRejected("Enter a valid HTTPS AI provider endpoint")
                }
                throw HomeCoreError.commandRejected(message)
            } catch {
                throw HomeCoreError.commandRejected("Enter a valid HTTPS AI provider endpoint")
            }
        }

        try await persistence.setSettings([
            AISettingsKeys.provider: normalized.providerKind?.rawValue,
            AISettingsKeys.openAIModel: normalized.openAIModel,
            AISettingsKeys.openAIEndpoint: normalized.openAIEndpoint,
            AISettingsKeys.anthropicModel: normalized.anthropicModel
        ])
    }

    /// Stores or clears one provider API key in the credential store. Passing
    /// nil or a blank key clears the secret. Keys are treated as opaque bytes;
    /// they are never written to SQLite, event payloads or diagnostics.
    public func setAIProviderAPIKey(_ apiKey: String?, for providerKind: AIProviderKind) async throws {
        let trimmed = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let secretData = trimmed.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
        let key: CredentialKey
        switch providerKind {
        case .openAICompatible:
            key = AICredentialKeys.openAIAPIKey
        case .anthropic:
            key = AICredentialKeys.anthropicAPIKey
        }
        try await credentialStore.setSecret(secretData, for: key)
    }

    /// Reads durable pending AI confirmations without constructing a provider.
    /// Restoration is local persistence maintenance only: it must not contact a
    /// provider, read provider keys, or fail merely because Ask HOMEos has not
    /// been configured yet. Expired rows are transitioned through the same
    /// evented maintenance path used by `AIAssistantService`.
    public func pendingAIConfirmations(now: Date = Date()) async throws -> [AIPendingConfirmation] {
        try await AIAssistantService.expireDueConfirmations(
            persistence: persistence,
            controller: self,
            now: now
        )
        return try await persistence.aiConfirmations(status: .pending)
    }

    /// Constructs an AI service from the securely stored provider selection.
    /// No provider object is retained by `HomeController`; the caller owns the
    /// service lifetime and can recreate it after settings change. The optional
    /// executor is only the final device-command backend seam; it plays no part in
    /// credential storage or provider construction.
    public func makeConfiguredAIAssistantService(
        confirmationLifetime: TimeInterval = 300,
        commandExecutor: AICommandExecutor? = nil
    ) async throws -> AIAssistantService {
        let settings = try await storedAIProviderSettings()
        guard let providerKind = settings.providerKind else {
            throw HomeCoreError.notConfigured("Choose an AI provider before using Ask HOMEos")
        }

        let configuration = AIProviderConfiguration(settings: settings)

        // Read only the selected provider's credential. Besides minimizing
        // secret exposure, this prevents an unrelated unavailable/corrupt
        // keychain item from blocking the configured provider.
        let openAIAPIKey: String?
        let anthropicAPIKey: String?
        switch providerKind {
        case .openAICompatible:
            openAIAPIKey = AIProviderConfigurationSupport.string(
                fromSecretData: try await credentialStore.secret(for: AICredentialKeys.openAIAPIKey)
            )
            anthropicAPIKey = nil
        case .anthropic:
            openAIAPIKey = nil
            anthropicAPIKey = AIProviderConfigurationSupport.string(
                fromSecretData: try await credentialStore.secret(for: AICredentialKeys.anthropicAPIKey)
            )
        }
        let provider: any AICommandProvider
        do {
            provider = try AIProviderConfigurationSupport.makeProvider(
                kind: providerKind,
                configuration: configuration,
                openAIAPIKey: openAIAPIKey,
                anthropicAPIKey: anthropicAPIKey
            )
        } catch let error as AIProviderConfigurationError {
            guard case .invalidEndpoint(let message) = error else {
                throw HomeCoreError.notConfigured("Stored AI provider endpoint must be a valid HTTPS URL")
            }
            throw HomeCoreError.notConfigured(message)
        }
        return makeAIAssistantService(
            provider: provider,
            confirmationLifetime: confirmationLifetime,
            commandExecutor: commandExecutor
        )
    }

    /// Constructs an AI service around an explicit provider. When `commandExecutor`
    /// is nil, execution retains the historical direct `HomeController.execute` path;
    /// callers can inject a narrow pipeline executor without changing provider or
    /// credential handling.
    public func makeAIAssistantService(
        provider: any AICommandProvider,
        confirmationLifetime: TimeInterval = 300,
        commandExecutor: AICommandExecutor? = nil
    ) -> AIAssistantService {
        AIAssistantService(
            controller: self,
            persistence: persistence,
            provider: provider,
            confirmationLifetime: confirmationLifetime,
            commandExecutor: commandExecutor
        )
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

        await setExecuting(deviceID, true)
        await publish(HomeEvent(kind: .commandAccepted, integrationID: device.integrationID, deviceID: deviceID, summary: "Command accepted"))
        do {
            let result = try await adapter.execute(command, on: deviceID)
            await setExecuting(deviceID, false)
            try? await persistence.saveCommandResult(result)
            await publish(HomeEvent(kind: result.status == .rejected ? .commandFailed : .commandCompleted, integrationID: device.integrationID, deviceID: deviceID, summary: result.message ?? "Command \(result.status.rawValue)"))
            return result
        } catch {
            await setExecuting(deviceID, false)
            await publish(HomeEvent(kind: .commandFailed, integrationID: device.integrationID, deviceID: deviceID, summary: "Command failed", payload: ["error": .string(SensitiveTextSanitizer.sanitize(String(describing: error)))]))
            throw error
        }
    }

    public func refreshAll() async {
        await refreshAdapters(sortedAdapters())
    }

    private func sortedAdapters() -> [any IntegrationAdapter] {
        adapters.values.sorted { $0.integrationID.rawValue < $1.integrationID.rawValue }
    }

    private func refreshAdapters(_ currentAdapters: [any IntegrationAdapter]) async {
        await withTaskGroup(of: Void.self) { group in
            for adapter in currentAdapters {
                group.addTask { [self] in
                    await refreshAdapterForRefreshAll(adapter)
                }
            }
        }
    }

    private func refreshAdapterForRefreshAll(_ adapter: any IntegrationAdapter) async {
        await setRefreshing(adapter.integrationID, true)
        do {
            try await adapter.refreshAll()
        } catch {
            await publish(HomeEvent(kind: .diagnostic, integrationID: adapter.integrationID, summary: "Refresh failed", payload: ["error": .string(SensitiveTextSanitizer.sanitize(String(describing: error)))]))
        }
        await setRefreshing(adapter.integrationID, false)
    }

    public func addTapoManualHost(id: IntegrationID, host: String) async throws {
        guard TapoAdapter.isValidManualIPv4(host),
              var integration = integrationCache[id],
              let adapter = adapters[id] as? TapoAdapter else {
            throw HomeCoreError.notConfigured("Enter a valid Tapo IPv4 address")
        }
        var hosts = Set(TapoAdapter.parseHosts(integration.config["manualHosts"]))
        hosts.insert(host)
        integration.config["manualHosts"] = hosts.sorted().joined(separator: ",")
        integrationCache[id] = integration
        try await persistence.saveIntegration(integration)
        await adapter.rememberManualHost(host)
        let health = await adapter.healthSnapshot
        if [.ready, .degraded, .offline].contains(health.state) {
            try await refreshIntegration(id: id)
        }
    }

    /// Removes one saved Tapo address (manual or discovered) from the persisted
    /// integration configuration and from the adapter's probe set.
    public func removeTapoHost(id: IntegrationID, host: String) async throws {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TapoAdapter.isValidIPv4(host),
              var integration = integrationCache[id] else {
            throw HomeCoreError.notConfigured("Unknown Tapo address")
        }
        var manual = Set(TapoAdapter.parseHosts(integration.config["manualHosts"]))
        manual.remove(host)
        integration.config["manualHosts"] = manual.sorted().joined(separator: ",")
        var discovered = Set(TapoAdapter.parseHosts(integration.config["tapoDiscoveryHosts"]))
        discovered.remove(host)
        integration.config["tapoDiscoveryHosts"] = discovered.sorted().joined(separator: ",")
        integrationCache[id] = integration
        try await persistence.saveIntegration(integration)
        if let adapter = adapters[id] as? TapoAdapter {
            await adapter.forgetHost(host)
        }
    }

    public func refreshIntegration(id: IntegrationID) async throws {
        guard let adapter = adapters[id] else {
            throw HomeCoreError.notConfigured("No adapter registered for \(id.rawValue)")
        }
        await setRefreshing(id, true)
        do {
            try await adapter.refreshAll()
            await setRefreshing(id, false)
        } catch {
            await setRefreshing(id, false)
            throw error
        }
    }

    public func applicationDidEnterForeground() async {
        isInForeground = true
        for id in deviceCache.keys {
            deviceCache[id]?.state.isStale = true
        }
        var adaptersNeedingRefresh: [any IntegrationAdapter] = []
        for adapter in sortedAdapters() {
            let wasStarted = await adapter.isStarted
            do {
                try await adapter.start()
                if wasStarted {
                    adaptersNeedingRefresh.append(adapter)
                }
            } catch {
                let health = await adapter.healthSnapshot
                if health.state == .offline {
                    scheduleAdapterStartRetry(for: adapter.integrationID, health: health)
                }
            }
        }
        await refreshAdapters(adaptersNeedingRefresh)
    }

    public func applicationDidEnterBackground() async {
        isInForeground = false
        cancelAdapterStartRetries()
        for adapter in adapters.values {
            await adapter.stop()
        }
    }

    private func scheduleAdapterStartRetry(for integrationID: IntegrationID, health: AdapterHealth) {
        guard isInForeground, adapterStartRetryTasks[integrationID] == nil else { return }
        let retryInterval = health.retryAt.map { max(0.1, $0.timeIntervalSinceNow) } ?? adapterStartRetryInterval
        adapterStartRetryTasks[integrationID] = Task { [weak self] in
            guard let self else { return }
            if retryInterval > 0 {
                try? await Task.sleep(nanoseconds: UInt64(retryInterval * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            await self.retryAdapterStart(integrationID)
        }
    }

    private func retryAdapterStart(_ integrationID: IntegrationID) async {
        adapterStartRetryTasks.removeValue(forKey: integrationID)
        guard isInForeground, let adapter = adapters[integrationID], !(await adapter.isStarted) else { return }
        do {
            try await adapter.start()
        } catch {
            let health = await adapter.healthSnapshot
            if health.state == .offline {
                scheduleAdapterStartRetry(for: integrationID, health: health)
            }
        }
    }

    private func cancelAdapterStartRetries() {
        for task in adapterStartRetryTasks.values {
            task.cancel()
        }
        adapterStartRetryTasks.removeAll()
    }

    public func recentEvents(limit: Int = 100) async -> [HomeEvent] {
        if let events = try? await persistence.recentEvents(limit: limit) {
            return events
        }
        return await eventBus.recentEvents(limit: limit)
    }

    public func createRoom(name: String, sortOrder: Int = 0) async throws -> Room {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw HomeCoreError.commandRejected("Room name cannot be empty")
        }
        guard let home = homes().first else {
            throw HomeCoreError.persistence("No home exists")
        }
        let room = Room(homeID: home.id, name: trimmedName, sortOrder: sortOrder)
        try await persistence.saveRoom(room)
        roomCache[room.id] = room
        await publish(HomeEvent(kind: .roomAdded, summary: "Room added: \(room.name)"))
        return room
    }

    public func renameRoom(id: RoomID, to name: String) async throws -> Room {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw HomeCoreError.commandRejected("Room name cannot be empty")
        }
        guard var room = roomCache[id] else {
            throw HomeCoreError.persistence("Unknown room \(id.rawValue)")
        }
        room.name = trimmedName
        try await persistence.saveRoom(room)
        roomCache[id] = room
        await publish(HomeEvent(kind: .roomUpdated, summary: "Room renamed: \(room.name)"))
        return room
    }

    public func deleteRoom(id: RoomID) async throws {
        guard let room = roomCache[id] else {
            throw HomeCoreError.persistence("Unknown room \(id.rawValue)")
        }
        let affectedDevices = deviceCache.values.filter { $0.roomID == id }
        try await persistence.deleteRoomAndUnassignDevices(id: id)
        roomCache.removeValue(forKey: id)
        for var device in affectedDevices {
            device.roomID = nil
            deviceCache[device.id] = device
            await publish(HomeEvent(kind: .deviceUpdated, integrationID: device.integrationID, deviceID: device.id, summary: "Device unassigned from deleted room: \(device.name)"))
        }
        await publish(HomeEvent(kind: .roomRemoved, summary: "Room removed: \(room.name)"))
    }

    public func assignDevice(_ deviceID: DeviceID, to roomID: RoomID?) async throws {
        if let roomID, roomCache[roomID] == nil {
            throw HomeCoreError.persistence("Unknown room \(roomID.rawValue)")
        }
        guard var device = deviceCache[deviceID] else {
            throw HomeCoreError.deviceUnavailable("Unknown device \(deviceID.rawValue)")
        }
        device.roomID = roomID
        deviceCache[deviceID] = device
        try await persistence.saveDevice(device)
        await publish(HomeEvent(kind: .deviceUpdated, integrationID: device.integrationID, deviceID: deviceID, summary: "Device room assignment updated: \(device.name)"))
    }
}
