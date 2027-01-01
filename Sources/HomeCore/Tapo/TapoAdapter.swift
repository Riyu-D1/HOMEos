import Foundation

struct TapoDeviceContext: Sendable {
    var endpoint: TapoDiscoveredDevice
    var smartProtocol: TapoSmartProtocol
    var device: Device
    var components: [String: Int]
    var lightEffectRules: JSONValue?
    var energyUsage: JSONValue?
    var currentPower: JSONValue?
    var emeterData: JSONValue?
    var identityMismatch: Bool = false
    var parentDeviceID: DeviceID? = nil
    var childComponentList: JSONValue? = nil
}

public actor TapoAdapter: IntegrationAdapter, InteractiveAuthenticatingAdapter, SigningOutAdapter, DeviceAutomationControllingAdapter {
    public typealias DiscoveryProvider = @Sendable () async throws -> [TapoDiscoveredDevice]

    public let integrationID: IntegrationID
    private var unsupportedDevices: [DeviceID: Device] = [:]
    public let kind: IntegrationKind = .tapo
    public var isStarted: Bool { started }
    public var healthSnapshot: AdapterHealth { healthBroadcaster.health() }
    var isPollingActive: Bool { pollingTask != nil }

    private let instance: IntegrationInstance
    private let credentialStore: any CredentialStore
    private let httpClient: any HTTPClient
    private let discoveryProvider: DiscoveryProvider
    private let unicastDiscovery: @Sendable (String) async throws -> [TapoDiscoveredDevice]
    private let allowsHTTPProbe: Bool
    private var savedHosts: Set<String>
    private var manualHosts: Set<String>
    private var lastKnownHosts: [DeviceID: String] = [:]
    private var discoveryFailures: [String] = []
    private var discoveryTask: Task<[Device], Error>?
    private var discoveryTaskEpoch: Int?
    static let rediscoveryInterval: TimeInterval = 60

    static func shouldRediscover(lastDiscoveryAt: Date?, now: Date) -> Bool {
        lastDiscoveryAt.map { now.timeIntervalSince($0) >= rediscoveryInterval } ?? true
    }
    private let eventBroadcaster = AdapterEventBroadcaster()
    private let healthBroadcaster = AdapterHealthBroadcaster(initial: .notConfigured)

    private var contexts: [DeviceID: TapoDeviceContext] = [:]
    private var pollingTask: Task<Void, Never>?
    private var credentials: TapoCredentials?
    private var credentialEpoch = 0
    private var started = false
    private var lastDiscoveryAt: Date?

    public init(
        instance: IntegrationInstance,
        credentialStore: any CredentialStore,
        httpClient: any HTTPClient = URLSessionHTTPClient(),
        savedHosts: [String] = [],
        unicastDiscovery: (@Sendable (String) async throws -> [TapoDiscoveredDevice])? = nil,
        discoveryProvider: DiscoveryProvider? = nil
    ) {
        self.instance = instance
        self.integrationID = instance.id
        self.credentialStore = credentialStore
        self.httpClient = httpClient
        let manual = Self.parseHosts(instance.config["manualHosts"]).filter(Self.isValidManualIPv4)
        self.manualHosts = Set(manual)
        self.savedHosts = Set(savedHosts.filter(Self.isValidIPv4) + manual + Self.parseHosts(instance.config["tapoDiscoveryHosts"]))
        // Injected discovery must never fall through to sockets during fixture tests.
        self.allowsHTTPProbe = discoveryProvider == nil
        self.unicastDiscovery = unicastDiscovery ?? { host in
            guard discoveryProvider == nil else { return [] }
            return try await TapoDiscoveryService(target: host, timeout: 2, packetCount: 2).discover()
        }
        self.discoveryProvider = discoveryProvider ?? {
            try await TapoDiscoveryService().discover()
        }
    }

    public nonisolated func eventStream() -> AsyncStream<AdapterEvent> {
        eventBroadcaster.stream()
    }

    public nonisolated func healthStream() -> AsyncStream<AdapterHealth> {
        healthBroadcaster.stream()
    }

    public func start() async throws {
        guard !started else { return }
        started = true
        credentials = try await loadCredentials()
        guard credentials != nil else {
            started = false
            publishHealth(AdapterHealth(state: .needsAuthentication, message: "Tapo username and password are required"))
            return
        }
        publishHealth(AdapterHealth(state: .authenticating, message: "Connecting to local Tapo devices"))
        do {
            _ = try await discoverDevices()
            startPollingIfNeeded()
        } catch {
            var startupError = error
            if shouldRefreshExistingContexts(after: error), !contexts.isEmpty {
                do {
                    try await refreshKnownDevices()
                    startPollingIfNeeded()
                    return
                } catch {
                    startupError = error
                }
            }
            started = false
            let state: AdapterHealthState
            if isAuthenticationError(startupError) {
                state = .needsAuthentication
            } else if isUnsupportedError(startupError) {
                state = .unsupported
            } else {
                state = .offline
            }
            publishHealth(AdapterHealth(state: state, message: redactedErrorMessage(startupError), retryAt: state == .offline ? Date().addingTimeInterval(30) : nil))
            throw startupError
        }
    }

    public func stop() async {
        credentialEpoch += 1
        discoveryTask?.cancel()
        started = false
        pollingTask?.cancel()
        pollingTask = nil
        for context in contexts.values {
            await context.smartProtocol.reset()
        }
    }

    public func discoverDevices() async throws -> [Device] {
        if let discoveryTask, discoveryTaskEpoch == credentialEpoch {
            return try await discoveryTask.value
        }
        let epoch = credentialEpoch
        let task = Task {
            defer {
                if discoveryTaskEpoch == epoch {
                    discoveryTask = nil
                    discoveryTaskEpoch = nil
                }
            }
            return try await self.performDiscovery()
        }
        discoveryTask = task
        discoveryTaskEpoch = epoch
        return try await task.value
    }

    private func performDiscovery() async throws -> [Device] {
        guard let credentials else {
            suspendPollingForReauthentication()
            publishHealth(AdapterHealth(state: .needsAuthentication, message: "Tapo username and password are required"))
            throw HomeCoreError.notConfigured("Tapo credentials are missing")
        }

        let discoveryEpoch = credentialEpoch
        guard !Task.isCancelled else { throw CancellationError() }
        lastDiscoveryAt = Date()
        let discoveryResult = try await discoverEndpoints(credentials: credentials)
        let endpoints = discoveryResult.endpoints
        let manualProbeErrors = discoveryResult.manualProbeErrors
        guard credentialEpoch == discoveryEpoch else { throw CancellationError() }
        savedHosts.formUnion(endpoints.map(\.host).filter(Self.isValidIPv4))
        var devices: [Device] = []
        var authenticatedSupportedCount = 0
        var failures: [String] = []
        var unsupported = 0
        var firstAuthenticationError: Error?
        var firstOperationalError: Error?
        var firstUnsupportedMessage: String?

        for endpoint in endpoints {
            guard credentialEpoch == discoveryEpoch, !Task.isCancelled else { throw CancellationError() }
            if !TapoDeviceMapper.isSupportedParentDevice(endpoint.deviceType),
               let placeholder = TapoDeviceMapper.unsupportedDevice(endpoint: endpoint, integrationID: integrationID) {
                var placeholder = placeholder
                placeholder.roomID = unsupportedDevices[placeholder.id]?.roomID
                if contexts[placeholder.id] != nil {
                    contexts[placeholder.id]?.identityMismatch = true
                    markDeviceUnavailable(placeholder.id, error: TapoTransportError.unsupported("Device type changed"))
                    contexts.removeValue(forKey: placeholder.id)
                }
                unsupportedDevices[placeholder.id] = placeholder
                devices.append(placeholder)
                unsupported += 1
                continue
            }
            do {
                let endpointContexts = try await initializeContexts(endpoint: endpoint, credentials: credentials)
                guard credentialEpoch == discoveryEpoch else {
                    if let first = endpointContexts.first {
                        await first.smartProtocol.reset()
                    }
                    throw CancellationError()
                }
                var discoveredIDs: Set<DeviceID> = []
                for var context in endpointContexts {
                    if let existingRoomID = contexts[context.device.id]?.device.roomID {
                        context.device.roomID = existingRoomID
                    }
                    discoveredIDs.insert(context.device.id)
                    if context.parentDeviceID == nil {
                        for oldID in contexts.keys.filter({ $0 != context.device.id && contexts[$0]?.parentDeviceID == nil && contexts[$0]?.endpoint.host == context.endpoint.host }) {
                            contexts[oldID]?.identityMismatch = true
                            markDeviceUnavailable(oldID, error: TapoTransportError.transport("Address now belongs to another device"))
                        }
                    }
                    contexts[context.device.id] = context
                    unsupportedDevices.removeValue(forKey: context.device.id)
                    devices.append(context.device)
                    authenticatedSupportedCount += 1
                }
                // Report devices as they are authenticated so a slow scan
                // never keeps earlier devices hidden from the UI.
                if authenticatedSupportedCount > 0 {
                    eventBroadcaster.publish(.devicesChanged(currentInventory()))
                }
                if let parent = endpointContexts.first(where: { $0.parentDeviceID == nil }) {
                    let host = parent.endpoint.host
                    let oldHost = lastKnownHosts.updateValue(host, forKey: parent.device.id)
                    if let oldHost, oldHost != host, !manualHosts.contains(oldHost),
                       !lastKnownHosts.values.contains(oldHost) {
                        savedHosts.remove(oldHost)
                    }
                    let staleChildIDs = contexts.keys.filter { contexts[$0]?.parentDeviceID == parent.device.id && !discoveredIDs.contains($0) }
                    for childID in staleChildIDs {
                        contexts.removeValue(forKey: childID)
                    }
                }
            } catch let error as CancellationError {
                throw error
            } catch let error as TapoTransportError {
                switch error {
                case .authentication:
                    if firstAuthenticationError == nil { firstAuthenticationError = error }
                    failures.append("\(endpoint.host): authentication failed")
                    continue
                case .unsupported(let message):
                    unsupported += 1
                    if firstUnsupportedMessage == nil { firstUnsupportedMessage = message }
                default:
                    if firstOperationalError == nil { firstOperationalError = error }
                }
                failures.append("\(endpoint.host): \(isUnsupportedError(error) ? "unsupported device" : "connection failed")")
            } catch {
                if firstOperationalError == nil { firstOperationalError = error }
                failures.append("\(endpoint.host): \(isUnsupportedError(error) ? "unsupported device" : "connection failed")")
            }
        }

        guard credentialEpoch == discoveryEpoch else {
            throw CancellationError()
        }
        eventBroadcaster.publish(.tapoDiscoveryHosts(savedHosts.sorted()))
        let respondingHosts = Set(endpoints.map(\.host))
        for host in savedHosts.sorted() where !respondingHosts.contains(host) {
            if let probeError = manualProbeErrors[host] {
                failures.append(Self.manualProbeFailure(host: host, error: probeError))
            } else {
                failures.append("\(host): no discovery response")
            }
        }
        discoveryFailures = failures
        if unsupported > 0 {
            discoveryFailures.append("Some Tapo devices are unsupported")
        }
        if authenticatedSupportedCount > 0 {
            let discoveredIDs = Set(devices.map(\.id))
            for id in contexts.keys.filter({ !discoveredIDs.contains($0) && contexts[$0]?.parentDeviceID == nil }) {
                markDeviceUnavailable(id, error: TapoTransportError.transport("Not found during discovery"))
            }
            let inventory = currentInventory()
            eventBroadcaster.publish(.devicesChanged(inventory))
            if !discoveryFailures.isEmpty {
                publishHealth(AdapterHealth(state: .degraded, message: discoveryFailures.joined(separator: "\n"), tapoDiscoveryIssues: discoveryFailures))
            } else {
                publishHealth(AdapterHealth(state: .ready))
            }
            return inventory
        }

        if let firstAuthenticationError {
            guard !contexts.isEmpty else { throw firstAuthenticationError }
            var recoveredDevices: [Device] = []
            var recoveryFailures: [String] = []
            var firstRecoveryError: Error?
            for existing in contexts.values.filter({ $0.parentDeviceID == nil }).sorted(by: { $0.endpoint.host < $1.endpoint.host }) {
                guard credentialEpoch == discoveryEpoch else {
                    throw CancellationError()
                }
                do {
                    let recoveredContexts = try await initializeContexts(endpoint: existing.endpoint, credentials: credentials)
                    guard credentialEpoch == discoveryEpoch else {
                        if let first = recoveredContexts.first {
                            await first.smartProtocol.reset()
                        }
                        throw CancellationError()
                    }
                    var recoveredIDs: Set<DeviceID> = []
                    for var recovered in recoveredContexts {
                        recovered.device.roomID = contexts[recovered.device.id]?.device.roomID
                        recoveredIDs.insert(recovered.device.id)
                        contexts[recovered.device.id] = recovered
                        recoveredDevices.append(recovered.device)
                        authenticatedSupportedCount += 1
                    }
                    if let parent = recoveredContexts.first(where: { $0.parentDeviceID == nil }) {
                        let staleChildIDs = contexts.keys.filter { contexts[$0]?.parentDeviceID == parent.device.id && !recoveredIDs.contains($0) }
                        for childID in staleChildIDs {
                            contexts.removeValue(forKey: childID)
                        }
                    }
                } catch let error as CancellationError {
                    throw error
                } catch {
                    if firstRecoveryError == nil { firstRecoveryError = error }
                    recoveryFailures.append("\(existing.endpoint.host): recovery failed")
                }
            }
            guard credentialEpoch == discoveryEpoch else {
                throw CancellationError()
            }
            if !recoveredDevices.isEmpty {
                let recoveredHosts = Set(recoveredDevices.compactMap { $0.metadata["host"] })
                discoveryFailures.removeAll { issue in recoveredHosts.contains { issue.hasPrefix("\($0): ") } }
                discoveryFailures += recoveryFailures
                let inventory = currentInventory()
                eventBroadcaster.publish(.devicesChanged(inventory))
                publishHealth(AdapterHealth(state: .degraded, message: discoveryFailures.joined(separator: "\n"), tapoDiscoveryIssues: discoveryFailures))
                return inventory
            }
            if let firstRecoveryError {
                throw firstRecoveryError
            }
            throw firstAuthenticationError
        }
        if let firstOperationalError {
            throw firstOperationalError
        }
        if let firstUnsupportedMessage {
            throw TapoTransportError.unsupported(firstUnsupportedMessage)
        }
        throw TapoTransportError.transport("No supported Tapo devices discovered")
    }

    public func refreshAll() async throws {
        do {
            _ = try await discoverDevices()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard credentials != nil else { throw error }
            guard !contexts.isEmpty else {
                let state: AdapterHealthState = isAuthenticationError(error) ? .needsAuthentication :
                    (isUnsupportedError(error) ? .unsupported : .offline)
                if state == .needsAuthentication { suspendPollingForReauthentication() }
                publishHealth(AdapterHealth(state: state, message: redactedErrorMessage(error),
                                            retryAt: state == .offline ? Date().addingTimeInterval(30) : nil,
                                            tapoDiscoveryIssues: discoveryFailures))
                throw error
            }
            try await refreshKnownDevices()
        }
    }

    private func currentInventory() -> [Device] {
        (contexts.values.map(\.device) + unsupportedDevices.values).sorted { $0.id.rawValue < $1.id.rawValue }
    }

    private func refreshKnownDevices() async throws {

        var errors: [Error] = []
        var refreshed = 0
        let parentIDs = contexts.compactMap { $0.value.parentDeviceID == nil ? $0.key : nil }.sorted(by: { $0.rawValue < $1.rawValue })
        let epoch = credentialEpoch
        for id in parentIDs {
            let session = contexts[id]?.smartProtocol
            do {
                try await refresh(deviceID: id)
                refreshed += 1
                if let host = contexts[id]?.endpoint.host {
                    discoveryFailures.removeAll { $0.hasPrefix("\(host): ") }
                }
            } catch {
                guard credentialEpoch == epoch, contexts[id]?.smartProtocol === session else { throw CancellationError() }
                if error is CancellationError { throw error }
                errors.append(error)
                markDeviceUnavailable(id, error: error)
            }
        }

        if refreshed == parentIDs.count {
            if discoveryFailures.isEmpty {
                publishHealth(AdapterHealth(state: .ready))
            } else {
                publishHealth(AdapterHealth(state: .degraded, message: discoveryFailures.joined(separator: "\n"), tapoDiscoveryIssues: discoveryFailures))
            }
        } else if refreshed > 0 {
            publishHealth(AdapterHealth(state: .degraded, message: (discoveryFailures + errors.map(redactedErrorMessage)).joined(separator: "\n"), tapoDiscoveryIssues: discoveryFailures))
        } else if let first = errors.first {
            let state: AdapterHealthState = isAuthenticationError(first) ? .needsAuthentication : .offline
            if state == .needsAuthentication {
                suspendPollingForReauthentication()
            }
            publishHealth(AdapterHealth(state: state, message: redactedErrorMessage(first), retryAt: state == .offline ? Date().addingTimeInterval(30) : nil))
            throw first
        }
    }

    public func refresh(deviceID: DeviceID) async throws {
        guard var context = contexts[deviceID] else {
            throw HomeCoreError.deviceUnavailable("Unknown Tapo device \(deviceID.rawValue)")
        }
        if let parentDeviceID = context.parentDeviceID {
            try await refresh(deviceID: parentDeviceID)
            return
        }
        guard !context.identityMismatch else {
            throw HomeCoreError.deviceUnavailable("Tapo device identity mismatch at \(context.endpoint.host); waiting for rediscovery")
        }

        var requests: [String: JSONValue] = ["get_device_info": .null]
        if context.components["energy_monitoring"] != nil {
            requests["get_energy_usage"] = .null
            if (context.components["energy_monitoring"] ?? 1) > 1 {
                requests["get_current_power"] = .null
                requests["get_emeter_data"] = .null
            }
        }
        if context.components["child_device"] != nil {
            requests["get_child_device_list"] = .null
            if context.endpoint.deviceType == "SMART.TAPOHUB" || context.childComponentList == nil {
                requests["get_child_device_component_list"] = .null
            }
        }
        let epoch = credentialEpoch
        let responses = try await context.smartProtocol.query(requests)
        guard credentialEpoch == epoch,
              contexts[deviceID]?.smartProtocol === context.smartProtocol,
              contexts[deviceID]?.identityMismatch == false else { throw CancellationError() }
        guard let info = optionalValue(responses["get_device_info"]) else {
            throw TapoTransportError.invalidResponse("Refresh did not return get_device_info")
        }
        if let reportedID = TapoDeviceMapper.nativeID(from: info, endpoint: context.endpoint), reportedID != context.device.nativeID {
            context.identityMismatch = true
            contexts[deviceID] = context
            throw HomeCoreError.deviceUnavailable("Tapo host \(context.endpoint.host) now reports a different device identity")
        }

        let energyUsage = optionalValue(responses["get_energy_usage"]) ?? context.energyUsage
        let currentPower = optionalValue(responses["get_current_power"]) ?? context.currentPower
        let emeterData = optionalValue(responses["get_emeter_data"]) ?? context.emeterData
        var lightEffectRules = context.lightEffectRules
        if context.components["light_effect"] != nil {
            lightEffectRules = try? await context.smartProtocol.query(method: "get_dynamic_light_effect_rules", params: .object(["start_index": .number(0)])) ?? lightEffectRules
        }
        let snapshot = TapoDeviceSnapshot(
            integrationID: integrationID,
            endpoint: context.endpoint,
            info: info,
            components: context.components,
            lightEffectRules: lightEffectRules,
            energyUsage: energyUsage,
            currentPower: currentPower,
            emeterData: emeterData
        )
        var device = try TapoDeviceMapper.device(from: snapshot)
        device.roomID = context.device.roomID
        context.device = device
        context.lightEffectRules = lightEffectRules
        context.energyUsage = energyUsage
        context.currentPower = currentPower
        context.emeterData = emeterData
        if context.components["child_device"] != nil {
            guard let childDeviceList = optionalValue(responses["get_child_device_list"]) else {
                throw TapoTransportError.invalidResponse("Refresh did not return the Tapo child device list")
            }
            if let childComponentList = validChildComponentList(optionalValue(responses["get_child_device_component_list"])) ?? context.childComponentList {
                context.childComponentList = childComponentList
                contexts[deviceID] = context
                try updateChildContexts(parentContext: context, childDeviceList: childDeviceList, childComponentList: childComponentList)
            } else {
                contexts[deviceID] = context
            }
        } else {
            contexts[deviceID] = context
        }
        eventBroadcaster.publish(.deviceStateChanged(device))
    }

    private func updateChildContexts(parentContext: TapoDeviceContext, childDeviceList: JSONValue, childComponentList: JSONValue) throws {
        let childContexts = try makeChildContexts(parentContext: parentContext, childDeviceList: childDeviceList, childComponentList: childComponentList)
        var seen: Set<DeviceID> = []
        var topologyChanged = false
        for var childContext in childContexts {
            if let existing = contexts[childContext.device.id] {
                childContext.device.roomID = existing.device.roomID
                contexts[childContext.device.id] = childContext
                eventBroadcaster.publish(.deviceStateChanged(childContext.device))
            } else {
                contexts[childContext.device.id] = childContext
                topologyChanged = true
            }
            seen.insert(childContext.device.id)
        }
        let staleChildIDs = contexts.keys.filter { contexts[$0]?.parentDeviceID == parentContext.device.id && !seen.contains($0) }
        for childID in staleChildIDs {
            contexts.removeValue(forKey: childID)
            topologyChanged = true
        }
        if topologyChanged {
            let devices = (contexts.values.map(\.device) + unsupportedDevices.values).sorted { $0.id.rawValue < $1.id.rawValue }
            eventBroadcaster.publish(.devicesChanged(devices))
        }
    }

    private func makeChildContexts(parentContext: TapoDeviceContext, childDeviceList: JSONValue, childComponentList: JSONValue) throws -> [TapoDeviceContext] {
        guard let childInfos = childDeviceList["child_device_list"]?.arrayValue else {
            throw TapoTransportError.invalidResponse("Tapo child device response did not contain child_device_list")
        }
        let componentsByID = childComponentsByID(from: childComponentList)
        var result: [TapoDeviceContext] = []
        for childInfo in childInfos {
            guard let childNativeID = childInfo["device_id"]?.stringValue,
                  let childComponents = componentsByID[childNativeID] else { continue }
            let snapshot = TapoDeviceSnapshot(
                integrationID: integrationID,
                endpoint: parentContext.endpoint,
                info: childInfo,
                components: childComponents,
                parentNativeID: parentContext.device.nativeID
            )
            let device = try TapoDeviceMapper.device(from: snapshot)
            var context = TapoDeviceContext(
                endpoint: parentContext.endpoint,
                smartProtocol: parentContext.smartProtocol,
                device: device,
                components: childComponents,
                lightEffectRules: nil,
                energyUsage: nil,
                currentPower: nil,
                emeterData: nil
            )
            context.parentDeviceID = parentContext.device.id
            result.append(context)
        }
        return result
    }

    private func childComponentsByID(from response: JSONValue) -> [String: [String: Int]] {
        guard let entries = response["child_component_list"]?.arrayValue else { return [:] }
        var result: [String: [String: Int]] = [:]
        for entry in entries {
            guard let deviceID = entry["device_id"]?.stringValue else { continue }
            result[deviceID] = TapoDeviceMapper.components(from: entry)
        }
        return result
    }

    public func execute(_ command: DeviceCommand, on deviceID: DeviceID) async throws -> CommandResult {
        guard let context = contexts[deviceID] else {
            throw HomeCoreError.deviceUnavailable("Unknown Tapo device \(deviceID.rawValue)")
        }
        guard !context.identityMismatch else {
            throw HomeCoreError.deviceUnavailable("Tapo device identity mismatch at \(context.endpoint.host); waiting for rediscovery")
        }
        try context.device.validate(command)
        if let parentDeviceID = context.parentDeviceID {
            guard let parentContext = contexts[parentDeviceID], !parentContext.identityMismatch else {
                throw HomeCoreError.deviceUnavailable("Tapo child device \(context.device.name) is waiting for parent rediscovery")
            }
            if context.device.connectivity != .online {
                throw HomeCoreError.deviceUnavailable("Tapo child device \(context.device.name) is offline")
            }
        }

        let requests = try commandRequests(command, context: context)
        for request in requests {
            if context.parentDeviceID != nil {
                _ = try await context.smartProtocol.queryChild(deviceID: context.device.nativeID, method: request.method, params: request.params)
            } else {
                _ = try await context.smartProtocol.query(method: request.method, params: request.params)
            }
        }
        if let editedRule = requests.last(where: { $0.method == "edit_dynamic_light_effect_rule" })?.params {
            let latestContext = contexts[deviceID] ?? context
            if let updatedRules = replacingEffectRule(editedRule, in: latestContext.lightEffectRules) {
                var updatedContext = latestContext
                updatedContext.lightEffectRules = updatedRules
                contexts[deviceID] = updatedContext
            }
        }
        try? await Task.sleep(nanoseconds: 350_000_000)

        var refreshed = false
        var message: String?
        do {
            try await refresh(deviceID: deviceID)
            refreshed = true
        } catch {
            message = "Command accepted but verification refresh failed: \(redactedErrorMessage(error))"
        }
        return CommandResult(deviceID: deviceID, command: command, status: .completed, refreshPerformed: refreshed, message: message)
    }

    // MARK: - Device-local automation rules

    private static let maximumCountdownDelaySeconds = 24 * 60 * 60

    public func automationSnapshot(deviceID: DeviceID) async throws -> DeviceAutomationSnapshot {
        let context = try automationContext(deviceID: deviceID, component: nil)
        var requests: [String: JSONValue] = [:]
        if context.components["schedule"] != nil {
            requests["get_schedule_rules"] = .object(["start_index": .number(0)])
        }
        if context.components["countdown"] != nil {
            requests["get_countdown_rules"] = .object(["start_index": .number(0)])
        }
        if context.components["antitheft"] != nil {
            requests["get_antitheft_rules"] = .object(["start_index": .number(0)])
        }
        guard !requests.isEmpty else {
            throw TapoTransportError.unsupported("Tapo device \(context.device.name) does not report schedule, timer or away-mode components")
        }
        let responses = try await automationQuery(context: context, requests: requests)
        return DeviceAutomationSnapshot(
            schedule: TapoAutomationMapper.scheduleList(from: responses["get_schedule_rules"] ?? nil),
            countdown: TapoAutomationMapper.countdownList(from: responses["get_countdown_rules"] ?? nil),
            awayMode: TapoAutomationMapper.awayModeList(from: responses["get_antitheft_rules"] ?? nil)
        )
    }

    public func addScheduleRule(_ rule: DeviceScheduleRule, deviceID: DeviceID) async throws -> DeviceScheduleRule {
        try rule.validate()
        let context = try automationContext(deviceID: deviceID, component: "schedule")
        let params = TapoAutomationMapper.wireScheduleRule(rule, includeID: false)
        let id: String
        do {
            let result = try await automationQuery(context: context, method: "add_schedule_rule", params: params)
            guard let returned = result?["id"]?.stringValue, !returned.isEmpty else {
                throw TapoTransportError.invalidResponse("add_schedule_rule did not return the device-assigned rule id")
            }
            id = returned
        } catch {
            // The add may have reached the device even though the response was
            // lost. Never replay it; re-read the rules and adopt the match.
            guard let existingID = await reconcileAddedRule(
                context: context,
                readMethod: "get_schedule_rules",
                proposedParams: params
            ) else {
                throw error
            }
            id = existingID
        }
        var added = rule
        added.id = id
        return added
    }

    /// Re-reads a rule list after an ambiguous add and returns the device id of
    /// a rule that matches the proposed write payload, or nil when the add did
    /// not land. Matching only checks the fields HOMEos sent so firmware-added
    /// fields (id, remaining time, etc.) do not prevent reconciliation.
    private func reconcileAddedRule(context: TapoDeviceContext, readMethod: String, proposedParams: JSONValue) async -> String? {
        guard let response = try? await automationQuery(
            context: context,
            requests: [readMethod: .object(["start_index": .number(0)])]
        ), let listResponse = response[readMethod] ?? nil else {
            return nil
        }
        let rules = listResponse["rule_list"]?.arrayValue ?? []
        let proposed = proposedParams.objectValue ?? [:]
        for candidate in rules.reversed() {
            guard let object = candidate.objectValue,
                  let id = object["id"]?.stringValue, !id.isEmpty else { continue }
            let matches = proposed.allSatisfy { key, value in
                guard let candidateValue = object[key] else { return false }
                return Self.jsonEquivalent(candidateValue, value)
            }
            if matches { return id }
        }
        return nil
    }

    private static func jsonEquivalent(_ lhs: JSONValue, _ rhs: JSONValue) -> Bool {
        switch (lhs, rhs) {
        case (.number(let a), .number(let b)): return a == b
        case (.string(let a), .string(let b)): return a == b
        case (.bool(let a), .bool(let b)): return a == b
        case (.null, .null): return true
        case (.array(let a), .array(let b)): return a.count == b.count && zip(a, b).allSatisfy { jsonEquivalent($0, $1) }
        case (.object(let a), .object(let b)):
            guard a.count == b.count else { return false }
            return a.allSatisfy { key, value in b[key].map { jsonEquivalent(value, $0) } ?? false }
        default: return false
        }
    }

    public func editScheduleRule(_ rule: DeviceScheduleRule, deviceID: DeviceID) async throws {
        try rule.validate()
        guard let id = rule.id, !id.isEmpty else {
            throw CommandValidationError.invalidValue("Editing a schedule rule requires its device-assigned id")
        }
        let context = try automationContext(deviceID: deviceID, component: "schedule")
        _ = try await automationQuery(
            context: context,
            method: "edit_schedule_rule",
            params: TapoAutomationMapper.wireScheduleRule(rule, includeID: true)
        )
    }

    public func removeScheduleRules(ids: [String], deviceID: DeviceID) async throws {
        guard !ids.isEmpty else {
            throw CommandValidationError.invalidValue("removeScheduleRules requires at least one rule id; use removeAllScheduleRules intentionally")
        }
        let context = try automationContext(deviceID: deviceID, component: "schedule")
        _ = try await automationQuery(
            context: context,
            method: "remove_schedule_rules",
            params: TapoAutomationMapper.removeScheduleRulesParameters(ids: ids)
        )
    }

    public func removeAllScheduleRules(deviceID: DeviceID) async throws {
        let context = try automationContext(deviceID: deviceID, component: "schedule")
        _ = try await automationQuery(
            context: context,
            method: "remove_schedule_rules",
            params: TapoAutomationMapper.removeScheduleRulesParameters(ids: nil)
        )
    }

    public func setScheduleEnabled(_ enabled: Bool, deviceID: DeviceID) async throws {
        let context = try automationContext(deviceID: deviceID, component: "schedule")
        _ = try await automationQuery(
            context: context,
            method: "set_schedule_all_enable",
            params: TapoAutomationMapper.setScheduleEnabledParameters(enabled)
        )
    }

    public func addCountdownTimer(delaySeconds: Int, desiredStates: [String: JSONValue], deviceID: DeviceID) async throws -> DeviceCountdownRule {
        let proposed = DeviceCountdownRule(delaySeconds: delaySeconds, remainingSeconds: delaySeconds, desiredStates: desiredStates)
        try proposed.validate(maximumDelaySeconds: Self.maximumCountdownDelaySeconds)
        let context = try automationContext(deviceID: deviceID, component: "countdown")
        let params = TapoAutomationMapper.wireCountdownRule(isEnabled: true, delaySeconds: delaySeconds, desiredStates: desiredStates)
        let id: String
        do {
            let result = try await automationQuery(context: context, method: "add_countdown_rule", params: params)
            guard let returned = result?["id"]?.stringValue, !returned.isEmpty else {
                throw TapoTransportError.invalidResponse("add_countdown_rule did not return the device-assigned timer id")
            }
            id = returned
        } catch {
            guard let existingID = await reconcileAddedRule(
                context: context,
                readMethod: "get_countdown_rules",
                proposedParams: params
            ) else {
                throw error
            }
            id = existingID
        }
        var added = proposed
        added.id = id
        return added
    }

    public func editCountdownTimer(_ rule: DeviceCountdownRule, deviceID: DeviceID) async throws {
        try rule.validate(maximumDelaySeconds: Self.maximumCountdownDelaySeconds)
        guard let id = rule.id, !id.isEmpty else {
            throw CommandValidationError.invalidValue("Editing a countdown timer requires its device-assigned id")
        }
        let context = try automationContext(deviceID: deviceID, component: "countdown")
        _ = try await automationQuery(
            context: context,
            method: "edit_countdown_rule",
            params: TapoAutomationMapper.wireCountdownRule(
                id: id,
                isEnabled: rule.isEnabled,
                delaySeconds: rule.delaySeconds,
                desiredStates: rule.desiredStates,
                additionalFields: rule.additionalFields
            )
        )
    }

    public func removeCountdownTimers(ids: [String], deviceID: DeviceID) async throws {
        guard !ids.isEmpty else {
            throw CommandValidationError.invalidValue("removeCountdownTimers requires at least one timer id; use removeAllCountdownTimers intentionally")
        }
        let context = try automationContext(deviceID: deviceID, component: "countdown")
        _ = try await automationQuery(
            context: context,
            method: "remove_countdown_rules",
            params: TapoAutomationMapper.removeCountdownRulesParameters(ids: ids)
        )
    }

    public func removeAllCountdownTimers(deviceID: DeviceID) async throws {
        let context = try automationContext(deviceID: deviceID, component: "countdown")
        _ = try await automationQuery(
            context: context,
            method: "remove_countdown_rules",
            params: TapoAutomationMapper.removeCountdownRulesParameters(ids: nil)
        )
    }

    public func replaceCountdownTimer(delaySeconds: Int, desiredStates: [String: JSONValue], deviceID: DeviceID) async throws -> DeviceCountdownRule {
        // Validate before touching the device, then prefer editing an existing
        // timer so a failed add can never leave the device without its timer.
        let proposed = DeviceCountdownRule(delaySeconds: delaySeconds, remainingSeconds: delaySeconds, desiredStates: desiredStates)
        try proposed.validate(maximumDelaySeconds: Self.maximumCountdownDelaySeconds)
        let context = try automationContext(deviceID: deviceID, component: "countdown")
        let response = try await automationQuery(context: context, requests: ["get_countdown_rules": .object(["start_index": .number(0)])])
        let existing = TapoAutomationMapper.countdownList(from: response["get_countdown_rules"] ?? nil)?.rules ?? []
        if let first = existing.first, let id = first.id, !id.isEmpty {
            var updated = first
            updated.isEnabled = true
            updated.delaySeconds = delaySeconds
            updated.remainingSeconds = delaySeconds
            updated.desiredStates = desiredStates
            try await editCountdownTimer(updated, deviceID: deviceID)
            let extraIDs = existing.dropFirst().compactMap(\.id).filter { !$0.isEmpty }
            if !extraIDs.isEmpty {
                try await removeCountdownTimers(ids: extraIDs, deviceID: deviceID)
            }
            return updated
        }
        return try await addCountdownTimer(delaySeconds: delaySeconds, desiredStates: desiredStates, deviceID: deviceID)
    }

    public func addAwayModeRule(_ rule: DeviceAwayModeRule, deviceID: DeviceID) async throws -> DeviceAwayModeRule {
        try rule.validate()
        let context = try automationContext(deviceID: deviceID, component: "antitheft")
        let params = TapoAutomationMapper.wireAwayModeRule(rule, includeID: false)
        let id: String
        do {
            let result = try await automationQuery(context: context, method: "add_antitheft_rule", params: params)
            guard let returned = result?["id"]?.stringValue, !returned.isEmpty else {
                throw TapoTransportError.invalidResponse("add_antitheft_rule did not return the device-assigned rule id")
            }
            id = returned
        } catch {
            guard let existingID = await reconcileAddedRule(
                context: context,
                readMethod: "get_antitheft_rules",
                proposedParams: params
            ) else {
                throw error
            }
            id = existingID
        }
        var added = rule
        added.id = id
        return added
    }

    public func editAwayModeRule(_ rule: DeviceAwayModeRule, deviceID: DeviceID) async throws {
        try rule.validate()
        guard let id = rule.id, !id.isEmpty else {
            throw CommandValidationError.invalidValue("Editing an away-mode rule requires its device-assigned id")
        }
        let context = try automationContext(deviceID: deviceID, component: "antitheft")
        _ = try await automationQuery(
            context: context,
            method: "edit_antitheft_rule",
            params: TapoAutomationMapper.wireAwayModeRule(rule, includeID: true)
        )
    }

    public func removeAwayModeRules(ids: [String], deviceID: DeviceID) async throws {
        guard !ids.isEmpty else {
            throw CommandValidationError.invalidValue("removeAwayModeRules requires at least one rule id; use removeAllAwayModeRules intentionally")
        }
        let context = try automationContext(deviceID: deviceID, component: "antitheft")
        _ = try await automationQuery(
            context: context,
            method: "remove_antitheft_rules",
            params: TapoAutomationMapper.removeAwayModeRulesParameters(ids: ids)
        )
    }

    public func removeAllAwayModeRules(deviceID: DeviceID) async throws {
        let context = try automationContext(deviceID: deviceID, component: "antitheft")
        _ = try await automationQuery(
            context: context,
            method: "remove_antitheft_rules",
            params: TapoAutomationMapper.removeAwayModeRulesParameters(ids: nil)
        )
    }

    public func setAwayModeEnabled(_ enabled: Bool, deviceID: DeviceID) async throws {
        let context = try automationContext(deviceID: deviceID, component: "antitheft")
        _ = try await automationQuery(
            context: context,
            method: "set_antitheft_all_enable",
            params: TapoAutomationMapper.setAwayModeEnabledParameters(enabled)
        )
    }

    private func automationContext(deviceID: DeviceID, component: String?) throws -> TapoDeviceContext {
        guard let context = contexts[deviceID] else {
            throw HomeCoreError.deviceUnavailable("Unknown Tapo device \(deviceID.rawValue)")
        }
        guard !context.identityMismatch else {
            throw HomeCoreError.deviceUnavailable("Tapo device identity mismatch at \(context.endpoint.host); waiting for rediscovery")
        }
        if let component, context.components[component] == nil {
            throw TapoTransportError.unsupported("Tapo device \(context.device.name) does not report the \(component) component")
        }
        if let parentDeviceID = context.parentDeviceID {
            guard let parentContext = contexts[parentDeviceID], !parentContext.identityMismatch else {
                throw HomeCoreError.deviceUnavailable("Tapo child device \(context.device.name) is waiting for parent rediscovery")
            }
        }
        return context
    }

    private func automationQuery(context: TapoDeviceContext, method: String, params: JSONValue) async throws -> JSONValue? {
        if context.parentDeviceID != nil {
            return try await context.smartProtocol.queryChild(deviceID: context.device.nativeID, method: method, params: params)
        }
        return try await context.smartProtocol.query(method: method, params: params)
    }

    private func automationQuery(context: TapoDeviceContext, requests: [String: JSONValue]) async throws -> [String: JSONValue?] {
        if context.parentDeviceID != nil {
            return try await context.smartProtocol.queryChild(deviceID: context.device.nativeID, requests: requests)
        }
        return try await context.smartProtocol.query(requests)
    }

    public func beginAuthentication(_ input: AuthenticationInput) async throws -> AuthenticationContinuation {
        guard case .usernamePassword(let username, let password) = input else {
            return .needsPassword(prompt: "Enter the TP-Link/Tapo account username and password")
        }
        credentialEpoch += 1
        let epoch = credentialEpoch
        let credentials = TapoCredentials(username: username, password: password)
        var previousCredentials = self.credentials
        self.credentials = credentials
        publishHealth(AdapterHealth(state: .authenticating, message: "Validating Tapo credentials locally"))
        if previousCredentials == nil {
            previousCredentials = try? await loadCredentials()
        }
        do {
            _ = try await discoverDevices()
            guard credentialEpoch == epoch else {
                return .failed(message: "Tapo authentication was cancelled")
            }
            try await storeCredentials(credentials)
            if started {
                startPollingIfNeeded()
            }
            return .authenticated
        } catch {
            let message = redactedErrorMessage(error)
            if credentialEpoch == epoch {
                self.credentials = previousCredentials
                let state: AdapterHealthState = previousCredentials == nil ? .needsAuthentication : .degraded
                publishHealth(AdapterHealth(state: state, message: message))
            }
            return .failed(message: message)
        }
    }

    public func continueAuthentication(_ input: AuthenticationInput) async throws -> AuthenticationContinuation {
        try await beginAuthentication(input)
    }

    public func cancelAuthentication() async {
        credentialEpoch += 1
        publishHealth(AdapterHealth(state: .needsAuthentication, message: "Tapo authentication was cancelled"))
    }

    public func signOut() async throws {
        credentialEpoch += 1
        pollingTask?.cancel()
        pollingTask = nil
        started = false
        for context in contexts.values {
            await context.smartProtocol.reset()
        }
        contexts = [:]
        unsupportedDevices = [:]
        discoveryFailures = []
        credentials = nil
        let empty: TapoCredentials? = nil
        try await credentialStore.setValue(empty, for: credentialKey())
        publishHealth(.notConfigured)
    }

    private func initializeContexts(endpoint: TapoDiscoveredDevice, credentials: TapoCredentials) async throws -> [TapoDeviceContext] {
        guard TapoDeviceMapper.isSupportedParentDevice(endpoint.deviceType) else {
            throw TapoTransportError.unsupported("Tapo device type \(endpoint.deviceType) at \(endpoint.host) is not in the initial plug/bulb/switch/hub adapter scope")
        }
        let transport = try makeTransport(endpoint: endpoint, credentials: credentials)
        let smartProtocol = TapoSmartProtocol(transport: transport)
        let initial = try await smartProtocol.query([
            "component_nego": .null,
            "get_device_info": .null
        ])
        guard let componentResponse = optionalValue(initial["component_nego"]) else {
            throw TapoTransportError.invalidResponse("Initial Tapo update did not return component_nego")
        }
        guard let info = optionalValue(initial["get_device_info"]) else {
            throw TapoTransportError.invalidResponse("Initial Tapo update did not return get_device_info")
        }
        let components = TapoDeviceMapper.components(from: componentResponse)

        var childDeviceList: JSONValue?
        var childComponentList: JSONValue?
        if components["child_device"] != nil {
            let childResponses = try await smartProtocol.query([
                "get_child_device_list": .null,
                "get_child_device_component_list": .null
            ])
            childDeviceList = optionalValue(childResponses["get_child_device_list"])
            childComponentList = validChildComponentList(optionalValue(childResponses["get_child_device_component_list"]))
        }

        var effectRules: JSONValue?
        if components["light_effect"] != nil {
            effectRules = try? await smartProtocol.query(method: "get_dynamic_light_effect_rules", params: .object(["start_index": .number(0)])) ?? nil
        }
        var energyUsage: JSONValue?
        var currentPower: JSONValue?
        var emeterData: JSONValue?
        if let energyVersion = components["energy_monitoring"] {
            if energyVersion > 1 {
                let energyResponses = try? await smartProtocol.query([
                    "get_energy_usage": .null,
                    "get_current_power": .null,
                    "get_emeter_data": .null
                ])
                energyUsage = energyResponses?["get_energy_usage"] ?? nil
                currentPower = energyResponses?["get_current_power"] ?? nil
                emeterData = energyResponses?["get_emeter_data"] ?? nil
            } else {
                energyUsage = try? await smartProtocol.query(method: "get_energy_usage") ?? nil
            }
        }

        var resolvedEndpoint = endpoint
        if let type = info["type"]?.stringValue {
            resolvedEndpoint.deviceType = type
        }
        if let model = info["model"]?.stringValue {
            resolvedEndpoint.deviceModel = model
        }
        if let deviceID = info["device_id"]?.stringValue {
            resolvedEndpoint.deviceID = deviceID
        }
        if let mac = info["mac"]?.stringValue {
            resolvedEndpoint.mac = mac
        }

        let snapshot = TapoDeviceSnapshot(
            integrationID: integrationID,
            endpoint: resolvedEndpoint,
            info: info,
            components: components,
            lightEffectRules: effectRules,
            energyUsage: energyUsage,
            currentPower: currentPower,
            emeterData: emeterData
        )
        let device = try TapoDeviceMapper.device(from: snapshot)
        var parentContext = TapoDeviceContext(
            endpoint: resolvedEndpoint,
            smartProtocol: smartProtocol,
            device: device,
            components: components,
            lightEffectRules: effectRules,
            energyUsage: energyUsage,
            currentPower: currentPower,
            emeterData: emeterData
        )
        parentContext.childComponentList = childComponentList
        var contexts = [parentContext]
        if let childDeviceList, let childComponentList {
            contexts.append(contentsOf: try makeChildContexts(parentContext: parentContext, childDeviceList: childDeviceList, childComponentList: childComponentList))
        }
        return contexts
    }

    private func shouldRefreshExistingContexts(after error: Error) -> Bool {
        if case TapoTransportError.transport = error {
            return true
        }
        return false
    }

    private func discoverEndpoints(credentials: TapoCredentials) async throws -> (endpoints: [TapoDiscoveredDevice], manualProbeErrors: [String: Error]) {
        // UDP unicast on every remembered address, even on a successful broadcast.
        // Run probes together so a missing device does not add two seconds per IP.
        async let broadcast = discoveryProvider()
        let hosts = savedHosts.sorted()
        let targeted = await withTaskGroup(of: [TapoDiscoveredDevice].self) { group in
            for host in hosts {
                group.addTask { [unicastDiscovery] in
                    (try? await unicastDiscovery(host)) ?? []
                }
            }
            var results: [TapoDiscoveredDevice] = []
            for await devices in group { results += devices }
            return results
        }
        var endpoints: [TapoDiscoveredDevice]
        do {
            endpoints = try await broadcast
        } catch {
            guard !targeted.isEmpty || !hosts.isEmpty else { throw error }
            endpoints = []
        }
        endpoints += targeted
        var manualProbeErrors: [String: Error] = [:]
        if allowsHTTPProbe {
            // Bounded manual fallback probing: at most 8 hosts, two at a time,
            // with preserved typed per-host errors instead of discarding them.
            let probeHosts = Array(hosts.filter { host in
                Self.isValidManualIPv4(host) && !endpoints.contains(where: { $0.host == host })
            }.prefix(8))
            // Sequential fallback probing keeps concurrency at one and the
            // whole pass bounded to at most 8 hosts and 24 seconds, so a
            // silent subnet cannot stall discovery indefinitely.
            let probeDeadline = Date().addingTimeInterval(24)
            for host in probeHosts {
                if Date() >= probeDeadline {
                    manualProbeErrors[host] = TapoTransportError.timeout("Manual host probe scan timed out")
                    continue
                }
                if Task.isCancelled { throw CancellationError() }
                do {
                    if let probed = try await probeManualHost(host, credentials: credentials) {
                        endpoints.append(probed)
                    } else {
                        manualProbeErrors[host] = TapoTransportError.transport("No response")
                    }
                } catch {
                    manualProbeErrors[host] = error
                }
            }
        }

        var unique: [String: TapoDiscoveredDevice] = [:]
        for endpoint in endpoints where Self.isValidIPv4(endpoint.host) {
            // Some devices announce both legacy and SMART protocols. Prefer SMART.
            if unique[endpoint.host] == nil || unique[endpoint.host]?.encryptionType == .xor {
                unique[endpoint.host] = endpoint
            }
        }
        return (Array(unique.values).sorted { $0.host < $1.host }, manualProbeErrors)
    }

    private func probeManualHost(_ host: String, credentials: TapoCredentials) async throws -> TapoDiscoveredDevice? {
        // TPAP first: its transport asks the device whether it is in TPAP mode
        // and refuses otherwise. A rejected TPAP login stops probing at once,
        // because TPAP devices lock out after repeated failures.
        let candidates: [(TapoEncryptionType, Int)] = [(.tpap, 1), (.klap, 2), (.klap, 1), (.aes, 1), (.aes, 2)]
        var lastError: Error?
        for (encryption, loginVersion) in candidates {
            let endpoint = TapoDiscoveredDevice(
                host: host,
                discoveryPort: 0,
                deviceType: "SMART.TAPOPLUG",
                encryptionType: encryption,
                loginVersion: loginVersion,
                supportsHTTPS: false,
                httpPort: 80
            )
            do {
                let transport = try makeTransport(endpoint: endpoint, credentials: credentials)
                let smartProtocol = TapoSmartProtocol(transport: transport)
                guard let info = try await smartProtocol.query(method: "get_device_info") ?? nil else {
                    continue
                }
                var resolved = endpoint
                resolved.deviceType = info["type"]?.stringValue ?? endpoint.deviceType
                resolved.deviceModel = info["model"]?.stringValue
                resolved.deviceID = info["device_id"]?.stringValue
                resolved.mac = info["mac"]?.stringValue
                return resolved
            } catch TapoTransportError.authentication(let code, let message) where encryption == .tpap {
                throw TapoTransportError.authentication(code: code, message: message)
            } catch {
                lastError = error
            }
        }
        if let lastError {
            throw lastError
        }
        return nil
    }

    private func makeTransport(endpoint: TapoDiscoveredDevice, credentials: TapoCredentials) throws -> any TapoTransport {
        guard let encryption = endpoint.encryptionType else {
            throw TapoTransportError.unsupported("Tapo device at \(endpoint.host) did not report an encryption type")
        }
        // Protocol auto-detect follows the device's own announcement: KLAP and
        // AES passthrough as before, TPAP when announced (Third-Party
        // Compatibility off). A TPAP device is never retried over KLAP.
        switch encryption {
        case .tpap:
            return TpapTransport(host: endpoint.host, info: endpoint.tpap, credentials: credentials, httpClient: httpClient, timeout: 5)
        case .klap:
            return KlapTransport(
                host: endpoint.host,
                port: endpoint.httpPort,
                version: endpoint.loginVersion >= 2 ? .v2 : .v1,
                credentials: credentials,
                httpClient: httpClient,
                timeout: 5
            )
        case .aes:
            guard !endpoint.supportsHTTPS else {
                throw TapoTransportError.unsupported("Tapo HTTPS AES camera transport is deferred")
            }
            return AesTransport(
                host: endpoint.host,
                port: endpoint.httpPort,
                loginVersion: endpoint.loginVersion,
                credentials: credentials,
                httpClient: httpClient,
                timeout: 5
            )
        case .xor:
            throw TapoTransportError.unsupported("Legacy XOR transport is not implemented in the first SMART Tapo milestone")
        }
    }

    private func commandRequests(_ command: DeviceCommand, context: TapoDeviceContext) throws -> [(method: String, params: JSONValue)] {
        switch command {
        case .setPower(let on):
            return [("set_device_info", .object(["device_on": .bool(on)]))]
        case .setBrightness(let percent):
            if percent == 0 {
                return [("set_device_info", .object(["device_on": .bool(false)]))]
            }
            if let activeEffectID = context.device.state[.lightEffectID]?.stringValue {
                return [try editEffectBrightnessRequest(context: context, effectID: activeEffectID, brightness: percent)]
            }
            return [("set_device_info", .object(keepingReportedPower(["brightness": .number(Double(percent))], context: context)))]
        case .setColorHSV(let hue, let saturation, let brightness):
            var params: [String: JSONValue] = [
                "color_temp": .number(0),
                "hue": .number(Double(hue)),
                "saturation": .number(Double(saturation))
            ]
            if let brightness {
                params["brightness"] = .number(Double(brightness))
            }
            return [("set_device_info", .object(keepingReportedPower(params, context: context)))]
        case .setColorTemperature(let kelvin, let brightness):
            var params: [String: JSONValue] = ["color_temp": .number(Double(kelvin))]
            if let brightness, brightness != 0 {
                params["brightness"] = .number(Double(brightness))
            }
            return [("set_device_info", .object(keepingReportedPower(params, context: context)))]
        case .setLightEffect(let effectID):
            var requests: [(method: String, params: JSONValue)] = []
            if let brightness = context.device.state[.brightnessPercent]?.intValue {
                requests.append(try editEffectBrightnessRequest(context: context, effectID: effectID, brightness: brightness))
            }
            requests.append(("set_dynamic_light_effect_rule_enable", .object([
                "enable": .bool(true),
                "id": .string(effectID)
            ])))
            return requests
        case .clearLightEffect:
            return [("set_dynamic_light_effect_rule_enable", .object(["enable": .bool(false)]))]
        case .setThermostatSetpoint(let celsius):
            guard isThermostatContext(context) else {
                throw CommandValidationError.unsupportedCapability(.thermostat)
            }
            let unit = context.device.metadata["tapo.temperatureUnit"]
            return [("set_device_info", .object([
                "target_temp": .number(TapoDeviceMapper.celsiusToTapoTemperature(celsius, unit: unit)),
                "frost_protection_on": .bool(false)
            ]))]
        case .setThermostatMode(let mode):
            guard isThermostatContext(context) else {
                throw CommandValidationError.unsupportedCapability(.thermostat)
            }
            switch mode {
            case .heat:
                return [("set_device_info", .object(["frost_protection_on": .bool(false)]))]
            case .off:
                return [("set_device_info", .object(["frost_protection_on": .bool(true)]))]
            case .manual, .schedule:
                throw CommandValidationError.invalidValue("Tapo TRVs expose only heat/off modes through this adapter")
            }
        default:
            throw CommandValidationError.unsupportedCapability(command.capabilityKind)
        }
    }

    /// L900 "zombie strip" mitigation (python-kasa PR #1680): an L900 can accept a
    /// brightness/HSV/colour-temperature write without `device_on`, keep reporting
    /// itself on, and leave the LEDs dark. When the cached state already says the
    /// light is on, restate `device_on:true` in the same write. When it is off the
    /// field is omitted so the write only preconfigures the light, as before.
    private func keepingReportedPower(_ params: [String: JSONValue], context: TapoDeviceContext) -> [String: JSONValue] {
        guard context.device.state[.power]?.boolValue == true else { return params }
        var params = params
        params["device_on"] = .bool(true)
        return params
    }

    private func isThermostatContext(_ context: TapoDeviceContext) -> Bool {
        context.device.metadata["tapo.category"] == "subg.trv" || context.components["temp_control"] != nil
    }

    private func editEffectBrightnessRequest(context: TapoDeviceContext, effectID: String, brightness: Int) throws -> (method: String, params: JSONValue) {
        guard var effect = TapoDeviceMapper.effectRule(id: effectID, from: context.lightEffectRules)?.objectValue else {
            throw TapoTransportError.invalidResponse("Tapo light-effect rules do not contain effect \(effectID)")
        }
        guard let states = effect["color_status_list"]?.arrayValue, !states.isEmpty else {
            throw TapoTransportError.invalidResponse("Tapo light effect \(effectID) does not report colour/brightness states")
        }
        var updatedStates: [JSONValue] = []
        updatedStates.reserveCapacity(states.count)
        for state in states {
            guard var values = state.arrayValue, values.count >= 4 else {
                throw TapoTransportError.invalidResponse("Tapo light effect \(effectID) reported a malformed colour/brightness state")
            }
            values[0] = .number(Double(brightness))
            updatedStates.append(.array(values))
        }
        effect["color_status_list"] = .array(updatedStates)
        return ("edit_dynamic_light_effect_rule", .object(effect))
    }

    private func replacingEffectRule(_ editedRule: JSONValue, in rules: JSONValue?) -> JSONValue? {
        guard var object = rules?.objectValue,
              var ruleList = object["rule_list"]?.arrayValue,
              let effectID = editedRule["id"]?.stringValue,
              let index = ruleList.firstIndex(where: { $0["id"]?.stringValue == effectID }) else {
            return nil
        }
        ruleList[index] = editedRule
        object["rule_list"] = .array(ruleList)
        return .object(object)
    }

    private func startPollingIfNeeded() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled, let self else { return }
                await self.pollTick()
            }
        }
    }

    func pollTick() async {
        guard started else { return }
        guard discoveryTask == nil else { return }
        do {
            if !Self.shouldRediscover(lastDiscoveryAt: lastDiscoveryAt, now: Date()) {
                if !contexts.isEmpty { try await refreshKnownDevices() }
            } else {
                try await refreshAll()
            }
        } catch is CancellationError {
            return
        } catch {
            // refreshKnownDevices/refreshAll already publish operational health.
            // Keep a ready adapter from looking healthy if a poll failed before
            // that health update ran.
            if healthBroadcaster.health().state == .ready {
                publishHealth(AdapterHealth(
                    state: .degraded,
                    message: redactedErrorMessage(error),
                    retryAt: Date().addingTimeInterval(30),
                    tapoDiscoveryIssues: discoveryFailures
                ))
            }
        }
    }

    private func markDeviceUnavailable(_ deviceID: DeviceID, error: Error) {
        guard var context = contexts[deviceID] else { return }
        context.device.connectivity = .offline
        context.device.state.isReachable = false
        context.device.state.isStale = true
        contexts[deviceID] = context
        eventBroadcaster.publish(.deviceStateChanged(context.device))
        guard context.parentDeviceID == nil else { return }
        for childID in contexts.keys.filter({ contexts[$0]?.parentDeviceID == deviceID }) {
            guard var childContext = contexts[childID] else { continue }
            childContext.device.connectivity = .offline
            childContext.device.state.isReachable = false
            childContext.device.state.isStale = true
            contexts[childID] = childContext
            eventBroadcaster.publish(.deviceStateChanged(childContext.device))
        }
    }

    public func rememberDevices(_ devices: [Device]) {
        for device in devices where device.metadata["tapo.parentDeviceID"] == nil {
            guard let host = device.metadata["host"], Self.isValidIPv4(host) else { continue }
            lastKnownHosts[device.id] = host
            savedHosts.insert(host)
        }
    }

    public func rememberManualHost(_ host: String) async {
        // If a scan is in progress, let it finish before adding an address
        // so the manual refresh cannot join a scan that omitted the new IP.
        if let discoveryTask { _ = try? await discoveryTask.value }
        guard Self.isValidManualIPv4(host) else { return }
        manualHosts.insert(host)
        savedHosts.insert(host)
    }

    /// Forgets one saved address so HOMEos no longer probes it. Devices already
    /// mapped keep their cached state; this only stops future discovery of that
    /// host. Persisted configuration is updated by the controller.
    public func forgetHost(_ host: String) async {
        if let discoveryTask { _ = try? await discoveryTask.value }
        manualHosts.remove(host)
        savedHosts.remove(host)
        lastKnownHosts = lastKnownHosts.filter { $0.value != host }
        eventBroadcaster.publish(.tapoDiscoveryHosts(savedHosts.sorted()))
    }

    /// Manual hosts must be private/local IPv4 addresses. Public internet
    /// addresses are rejected so HOMEos never probes outside the LAN.
    public static func isValidManualIPv4(_ host: String) -> Bool {
        guard isValidIPv4(host), let octets = ipv4Octets(host) else { return false }
        switch (octets[0], octets[1]) {
        case (10, _): return true
        case (172, 16...31): return true
        case (192, 168): return true
        case (169, 254): return true
        case (127, _): return true
        default: return false
        }
    }

    private static func ipv4Octets(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let values = parts.compactMap { Int($0) }
        return values.count == 4 ? values : nil
    }

    private static func manualProbeFailure(host: String, error: Error) -> String {
        if case TapoTransportError.authentication = error {
            return "\(host): authentication failed"
        }
        if case TapoTransportError.unsupported = error {
            return "\(host): unsupported device"
        }
        return "\(host): no discovery response"
    }

    public static func isValidIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            guard let octet = UInt8(part) else { return false }
            return String(octet) == part
        } && host != "0.0.0.0" && host != "255.255.255.255"
    }

    public static func parseHosts(_ value: String?) -> [String] {
        (value ?? "")
            .split { $0 == "," || $0 == ";" || $0 == " " || $0 == "\n" }
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter(Self.isValidIPv4)
    }

    private func credentialKey() -> CredentialKey {
        let account = instance.config["account"] ?? "default"
        return .integration(.tapo, account: account, kind: "cloud-credentials")
    }

    private func loadCredentials() async throws -> TapoCredentials? {
        try await credentialStore.value(for: credentialKey(), as: TapoCredentials.self)
    }

    private func storeCredentials(_ credentials: TapoCredentials) async throws {
        try await credentialStore.setValue(credentials, for: credentialKey())
    }

    private func suspendPollingForReauthentication() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    private func publishHealth(_ health: AdapterHealth) {
        healthBroadcaster.publish(health)
    }

    private func optionalValue(_ value: JSONValue??) -> JSONValue? {
        value ?? nil
    }

    private func validChildComponentList(_ value: JSONValue?) -> JSONValue? {
        guard let value, value["child_component_list"]?.arrayValue != nil else { return nil }
        return value
    }


    private func isAuthenticationError(_ error: Error) -> Bool {
        if case TapoTransportError.authentication = error {
            return true
        }
        return false
    }

    private func isUnsupportedError(_ error: Error) -> Bool {
        if case TapoTransportError.unsupported = error {
            return true
        }
        return false
    }

    private func redactedErrorMessage(_ error: Error) -> String {
        var message = String(describing: error)
        if let password = credentials?.password, !password.isEmpty {
            message = message.replacingOccurrences(of: password, with: "<redacted>")
        }
        if let username = credentials?.username, !username.isEmpty {
            message = message.replacingOccurrences(of: username, with: "<redacted>")
        }
        return SensitiveTextSanitizer.sanitize(message)
    }
}
