import Foundation

public actor RingAdapter: IntegrationAdapter, InteractiveAuthenticatingAdapter, SigningOutAdapter {
    public typealias Sleep = @Sendable (TimeInterval) async -> Void

    private struct CommandStateOverride {
        var value: StateValue
        var suppressUntil: Date
    }

    public let integrationID: IntegrationID
    public let kind: IntegrationKind = .ring
    public var isStarted: Bool { started }
    public var healthSnapshot: AdapterHealth { healthBroadcaster.health() }
    var isPollingActive: Bool { pollingTask != nil }

    private let instance: IntegrationInstance
    private let credentialStore: any CredentialStore
    private let client: RingAPIClient
    private let pollInterval: TimeInterval
    private let commandRefreshDelay: TimeInterval
    private let sleep: Sleep
    private let dateProvider: @Sendable () -> Date
    private let eventBroadcaster = AdapterEventBroadcaster()
    private let healthBroadcaster = AdapterHealthBroadcaster(initial: .notConfigured)
    private let refreshSemaphore = AsyncSemaphore(value: 1)

    private var storedSession: RingStoredSession?
    private var pendingUsername: String?
    private var pendingPassword: String?
    private var pendingHardwareID: String?
    private var contexts: [DeviceID: Device] = [:]
    private var pollingTask: Task<Void, Never>?
    private var sessionCreated = false
    private var sessionCreatedAt: Date?
    private var credentialEpoch = 0
    private var started = false
    var nextPollNotBefore: Date?
    private var seenEventIDs: [DeviceID: Set<String>] = [:]
    private var seenEventOrder: [DeviceID: [String]] = [:]
    private var establishedEventDeviceIDs: Set<DeviceID> = []
    private var commandStateOverrides: [DeviceID: [StateKey: CommandStateOverride]] = [:]

    public init(
        instance: IntegrationInstance,
        credentialStore: any CredentialStore,
        httpClient: any HTTPClient = URLSessionHTTPClient()
    ) {
        self.init(
            instance: instance,
            credentialStore: credentialStore,
            client: RingAPIClient(httpClient: httpClient),
            pollInterval: 60,
            commandRefreshDelay: 5,
            sleep: { seconds in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
        )
    }

    init(
        instance: IntegrationInstance,
        credentialStore: any CredentialStore,
        client: RingAPIClient,
        pollInterval: TimeInterval,
        commandRefreshDelay: TimeInterval,
        sleep: @escaping Sleep,
        dateProvider: @escaping @Sendable () -> Date = Date.init
    ) {
        self.instance = instance
        self.integrationID = instance.id
        self.credentialStore = credentialStore
        self.client = client
        self.pollInterval = pollInterval
        self.commandRefreshDelay = commandRefreshDelay
        self.sleep = sleep
        self.dateProvider = dateProvider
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
        storedSession = try await loadSession()
        guard storedSession != nil else {
            started = false
            publishHealth(AdapterHealth(state: .needsAuthentication, message: "Ring username/password or refresh token is required"))
            return
        }
        publishHealth(AdapterHealth(state: .authenticating, message: "Connecting to Ring"))
        do {
            _ = try await discoverDevices()
            _ = publishEventHistoryOutcomeHealth(await refreshEventHistory())
            if healthBroadcaster.health().state != .needsAuthentication {
                startPollingIfNeeded()
            }
        } catch {
            started = false
            let state: AdapterHealthState = isAuthenticationFailure(error) ? .needsAuthentication : .offline
            publishHealth(AdapterHealth(state: state, message: redactedErrorMessage(error), retryAt: state == .offline ? Date().addingTimeInterval(retryDelay(for: [error])) : nil))
            throw error
        }
    }

    public func stop() async {
        started = false
        pollingTask?.cancel()
        pollingTask = nil
    }

    public func discoverDevices() async throws -> [Device] {
        try await fetchRingDevices()
    }

    public func refreshAll() async throws {
        _ = publishEventHistoryOutcomeHealth(try await refreshAllWithEventOutcome())
        if started, healthBroadcaster.health().state != .needsAuthentication {
            startPollingIfNeeded()
        }
    }

    @discardableResult
    func refreshAllWithEventOutcome() async throws -> (eligibleCount: Int, failures: [Error]) {
        _ = try await fetchRingDevices()
        return await refreshEventHistory()
    }

    public func refresh(deviceID: DeviceID) async throws {
        guard contexts[deviceID] != nil else {
            throw HomeCoreError.deviceUnavailable("Unknown Ring device \(deviceID.rawValue)")
        }
        _ = try await fetchRingDevices()
    }

    public func execute(_ command: DeviceCommand, on deviceID: DeviceID) async throws -> CommandResult {
        guard let device = contexts[deviceID] else {
            throw HomeCoreError.deviceUnavailable("Unknown Ring device \(deviceID.rawValue)")
        }
        try device.validate(command)

        switch command {
        case .setCameraLight(let on):
            try await authenticatedRequest { session in
                try await client.setCameraLight(on, deviceNativeID: device.nativeID, accessToken: session.tokens.accessToken, hardwareID: session.hardwareID)
            }
        case .setSiren(let on):
            try await authenticatedRequest { session in
                try await client.setSiren(on, deviceNativeID: device.nativeID, accessToken: session.tokens.accessToken, hardwareID: session.hardwareID)
            }
        default:
            throw CommandValidationError.unsupportedCapability(command.capabilityKind)
        }

        var updated = device
        var override: (key: StateKey, value: StateValue)?
        switch command {
        case .setCameraLight(let on):
            updated.state[.cameraLightOn] = .bool(on)
            override = (.cameraLightOn, .bool(on))
        case .setSiren(let on):
            updated.state[.sirenActive] = .bool(on)
            override = (.sirenActive, .bool(on))
        default: break
        }
        if let override, commandRefreshDelay > 0 {
            commandStateOverrides[deviceID, default: [:]][override.key] = CommandStateOverride(
                value: override.value,
                suppressUntil: dateProvider().addingTimeInterval(commandRefreshDelay)
            )
        }
        contexts[deviceID] = updated
        eventBroadcaster.publish(.deviceStateChanged(updated))

        var refreshed = false
        var message: String?
        if commandRefreshDelay > 0 {
            await sleep(commandRefreshDelay)
        }
        do {
            _ = try await fetchRingDevices()
            refreshed = true
        } catch {
            message = "Command accepted but verification refresh failed: \(redactedErrorMessage(error))"
        }
        return CommandResult(deviceID: deviceID, command: command, status: .completed, refreshPerformed: refreshed, message: message)
    }

    public func beginAuthentication(_ input: AuthenticationInput) async throws -> AuthenticationContinuation {
        switch input {
        case .usernamePassword(let username, let password):
            credentialEpoch += 1
            let hardwareID = storedSession?.hardwareID ?? UUID().uuidString.lowercased()
            pendingUsername = username
            pendingPassword = password
            pendingHardwareID = hardwareID
            return try await passwordLogin(username: username, password: password, hardwareID: hardwareID, oneTimeCode: nil)
        case .refreshToken(let token):
            credentialEpoch += 1
            return try await refreshTokenLogin(token)
        default:
            return .needsPassword(prompt: "Enter the Ring account username and password")
        }
    }

    public func continueAuthentication(_ input: AuthenticationInput) async throws -> AuthenticationContinuation {
        guard case .oneTimeCode(let code) = input else {
            return .needsOneTimeCode(prompt: "Enter the Ring verification code")
        }
        guard let username = pendingUsername, let password = pendingPassword, let hardwareID = pendingHardwareID else {
            return .failed(message: "Ring authentication session expired; start again")
        }
        do {
            return try await passwordLogin(username: username, password: password, hardwareID: hardwareID, oneTimeCode: code)
        } catch RingError.invalidOneTimeCode {
            return .needsOneTimeCode(prompt: "Invalid Ring verification code; try again")
        }
    }

    public func cancelAuthentication() async {
        credentialEpoch += 1
        pendingUsername = nil
        pendingPassword = nil
        pendingHardwareID = nil
        publishHealth(AdapterHealth(state: .needsAuthentication, message: "Ring authentication was cancelled"))
    }

    public func signOut() async throws {
        credentialEpoch += 1
        pollingTask?.cancel()
        pollingTask = nil
        started = false
        // Clear every in-memory account identifier, including the transient
        // 2FA inputs, before touching the credential store.
        pendingUsername = nil
        pendingPassword = nil
        pendingHardwareID = nil
        storedSession = nil
        contexts = [:]
        commandStateOverrides = [:]
        sessionCreated = false
        sessionCreatedAt = nil
        let empty: RingStoredSession? = nil
        // A failed Keychain deletion must surface: callers may only report a
        // successful sign-out when the stored session is actually gone.
        try {
            try await credentialStore.setValue(empty, for: credentialKey())
        } catch {
            publishHealth(AdapterHealth(state: .degraded, message: "Ring signed out on this iPad, but the Keychain session couldn’t be deleted. Try again."))
            throw error
        }
        publishHealth(.notConfigured)
        // Publish a device-less snapshot so cached Ring devices/history vanish
        // on sign-out rather than lingering as stale tiles.
        eventBroadcaster.publish(.devicesChanged([]))
    }

    public func eventHistory(deviceID: DeviceID, limit: Int = 10) async throws -> [RingEventRecord] {
        guard let device = contexts[deviceID] else {
            throw HomeCoreError.deviceUnavailable("Unknown Ring device \(deviceID.rawValue)")
        }
        let response = try await authenticatedRequest { session in
            try await client.deviceHistory(deviceNativeID: device.nativeID, limit: limit, accessToken: session.tokens.accessToken, hardwareID: session.hardwareID)
        }
        return try RingDeviceMapper.events(from: response, deviceNativeID: device.nativeID)
    }

    public func snapshot(deviceID: DeviceID) async throws -> Data {
        guard let device = contexts[deviceID] else {
            throw HomeCoreError.deviceUnavailable("Unknown Ring device \(deviceID.rawValue)")
        }
        guard device.connectivity == .online else {
            throw HomeCoreError.deviceUnavailable("Ring device \(deviceID.rawValue) is offline")
        }
        return try await authenticatedRequest { session in
            try await client.snapshot(deviceNativeID: device.nativeID, accessToken: session.tokens.accessToken, hardwareID: session.hardwareID)
        }
    }

    /// Signalling ticket and numeric doorbot ID for one foreground live-view call.
    public func liveViewTicket(deviceID: DeviceID) async throws -> RingLiveViewTicket {
        guard let device = contexts[deviceID], device.supports(.camera) else {
            throw HomeCoreError.deviceUnavailable("Unknown Ring camera \(deviceID.rawValue)")
        }
        guard device.connectivity == .online else {
            throw HomeCoreError.deviceUnavailable("Ring device \(deviceID.rawValue) is offline")
        }
        guard let doorbotID = Int(device.nativeID) else {
            throw HomeCoreError.unsupported("Ring device \(deviceID.rawValue) has no numeric doorbot ID")
        }
        let ticket = try await authenticatedRequest { session in
            try await client.signallingTicket(accessToken: session.tokens.accessToken, hardwareID: session.hardwareID)
        }
        return RingLiveViewTicket(ticket: ticket, doorbotID: doorbotID)
    }

    public func recordingURL(deviceID: DeviceID, dingID: String, transcoded: Bool = false) async throws -> URL {
        guard contexts[deviceID] != nil else {
            throw HomeCoreError.deviceUnavailable("Unknown Ring device \(deviceID.rawValue)")
        }
        return try await authenticatedRequest { session in
            try await client.recordingURL(dingID: dingID, transcoded: transcoded, accessToken: session.tokens.accessToken, hardwareID: session.hardwareID)
        }
    }

    private func passwordLogin(username: String, password: String, hardwareID: String, oneTimeCode: String?) async throws -> AuthenticationContinuation {
        let epoch = credentialEpoch
        publishHealth(AdapterHealth(state: .authenticating, message: "Authenticating with Ring"))
        do {
            let result = try await client.passwordLogin(username: username, password: password, hardwareID: hardwareID, oneTimeCode: oneTimeCode)
            switch result {
            case .authenticated(let tokens):
                let session = RingStoredSession(hardwareID: hardwareID, tokens: tokens, username: username)
                try await persist(session: session, expectedEpoch: epoch)
                pendingUsername = nil
                pendingPassword = nil
                pendingHardwareID = nil
                sessionCreated = false
                sessionCreatedAt = nil
                publishPolledReadyHealth()
                if started {
                    startPollingIfNeeded()
                }
                return .authenticated
            case .needsOneTimeCode(let prompt):
                publishHealth(AdapterHealth(state: .needsAuthentication, message: prompt))
                return .needsOneTimeCode(prompt: prompt)
            }
        } catch RingError.invalidOneTimeCode {
            let prompt = "Invalid Ring verification code; try again"
            publishHealth(AdapterHealth(state: .needsAuthentication, message: prompt))
            return .needsOneTimeCode(prompt: prompt)
        } catch {
            pendingUsername = nil
            pendingPassword = nil
            pendingHardwareID = nil
            let message = redactedErrorMessage(error).replacingOccurrences(of: password, with: "<redacted>")
            publishHealth(AdapterHealth(state: .needsAuthentication, message: message))
            return .failed(message: message)
        }
    }

    private func refreshTokenLogin(_ token: String) async throws -> AuthenticationContinuation {
        let epoch = credentialEpoch
        let parsed = parseRefreshToken(token)
        publishHealth(AdapterHealth(state: .authenticating, message: "Refreshing Ring token"))
        do {
            let tokens = try await client.refresh(refreshToken: parsed.refreshToken, hardwareID: parsed.hardwareID)
            let session = RingStoredSession(hardwareID: parsed.hardwareID, tokens: tokens, username: storedSession?.username)
            try await persist(session: session, expectedEpoch: epoch)
            sessionCreated = false
            sessionCreatedAt = nil
            publishPolledReadyHealth()
            if started {
                startPollingIfNeeded()
            }
            return .authenticated
        } catch {
            let message = redactedErrorMessage(error)
            publishHealth(AdapterHealth(state: .needsAuthentication, message: message))
            return .failed(message: message)
        }
    }

    private func parseRefreshToken(_ token: String) -> (refreshToken: String, hardwareID: String) {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = Data(base64Encoded: trimmedToken, options: .ignoreUnknownCharacters),
           let object = try? JSONValue.decode(data: data),
           let refreshToken = object["rt"]?.stringValue {
            return (refreshToken, object["hid"]?.stringValue ?? storedSession?.hardwareID ?? UUID().uuidString.lowercased())
        }
        return (trimmedToken, storedSession?.hardwareID ?? UUID().uuidString.lowercased())
    }

    private func fetchRingDevices() async throws -> [Device] {
        let response = try await authenticatedRequest { session in
            try await client.ringDevices(accessToken: session.tokens.accessToken, hardwareID: session.hardwareID)
        }
        RingDiagnostics.logInventory(response)
        let mapped = RingDeviceMapper.devices(from: response, integrationID: integrationID)
        var devices: [Device] = []
        var newContexts: [DeviceID: Device] = [:]
        let now = dateProvider()
        for item in mapped {
            var device = item
            device.roomID = contexts[device.id]?.roomID
            if var overrides = commandStateOverrides[device.id] {
                for (key, override) in overrides {
                    if override.suppressUntil > now {
                        device.state[key] = override.value
                    } else {
                        overrides.removeValue(forKey: key)
                    }
                }
                commandStateOverrides[device.id] = overrides.isEmpty ? nil : overrides
            }
            if let previous = contexts[device.id], semanticallyEquivalent(device, previous) {
                device.state.updatedAt = previous.state.updatedAt
            }
            newContexts[device.id] = device
            devices.append(device)
        }
        contexts = newContexts
        eventBroadcaster.publish(.devicesChanged(devices))
        return devices.sorted { $0.id.rawValue < $1.id.rawValue }
    }

    private func refreshEventHistory() async -> (eligibleCount: Int, failures: [Error]) {
        var outcome = (eligibleCount: 0, failures: [Error]())
        for device in contexts.values.sorted(by: { $0.id.rawValue < $1.id.rawValue }) {
            guard device.supports(.motionEvents) || device.supports(.dingEvents) else { continue }
            outcome.eligibleCount += 1
            do {
                let events = try await eventHistory(deviceID: device.id, limit: 10)
                publishNewEvents(events, for: device)
            } catch {
                outcome.failures.append(error)
                await publishDiagnostic("Ring event history refresh failed for \(device.name)", error: error)
            }
        }
        return outcome
    }

    private func publishNewEvents(_ events: [RingEventRecord], for device: Device) {
        var deviceSeenEventIDs = seenEventIDs[device.id] ?? []
        var deviceSeenEventOrder = seenEventOrder[device.id] ?? []
        let newEvents = events.filter { !deviceSeenEventIDs.contains($0.id) }.sorted { ($0.occurredAt ?? .distantPast) < ($1.occurredAt ?? .distantPast) }
        for event in events where deviceSeenEventIDs.insert(event.id).inserted {
            deviceSeenEventOrder.append(event.id)
        }
        if deviceSeenEventOrder.count > 1_000 {
            let removed = Array(deviceSeenEventOrder.prefix(deviceSeenEventOrder.count - 1_000))
            deviceSeenEventIDs.subtract(removed)
            deviceSeenEventOrder.removeFirst(removed.count)
        }
        seenEventIDs[device.id] = deviceSeenEventIDs
        seenEventOrder[device.id] = deviceSeenEventOrder
        guard establishedEventDeviceIDs.contains(device.id) else {
            establishedEventDeviceIDs.insert(device.id)
            return
        }
        for event in newEvents {
            let kind: HomeEventKind? = event.kind == "motion" ? .ringMotion : (event.kind == "ding" ? .ringDing : nil)
            guard let kind else { continue }
            eventBroadcaster.publish(.homeEvent(HomeEvent(
                kind: kind,
                integrationID: integrationID,
                deviceID: device.id,
                occurredAt: event.occurredAt ?? Date(),
                summary: event.kind == "motion" ? "Motion detected by \(device.name)" : "Doorbell pressed at \(device.name)",
                payload: [
                    "ring.eventID": .string(event.id),
                    "ring.state": event.state.map(StateValue.string) ?? .null,
                    "ring.recordingStatus": event.recordingStatus.map(StateValue.string) ?? .null
                ]
            )))
        }
    }

    private func authenticatedRequest<T>(_ operation: (RingStoredSession) async throws -> T) async throws -> T {
        var attemptedAccessToken: String?
        do {
            let session = try await prepareSession()
            attemptedAccessToken = session.tokens.accessToken
            return try await operation(session)
        } catch RingError.unauthorized {
            _ = try await refreshStoredSession(force: true, supersedingUnauthorizedAccessToken: attemptedAccessToken)
            let session = try await prepareSession()
            return try await operation(session)
        }
    }

    private func prepareSession() async throws -> RingStoredSession {
        let session = try await ensureFreshSession()
        let sessionIsExpired = sessionCreatedAt.map { Date().timeIntervalSince($0) >= 12 * 60 * 60 } ?? true
        if !sessionCreated || sessionIsExpired {
            try await client.createSession(accessToken: session.tokens.accessToken, hardwareID: session.hardwareID, deviceModel: instance.config["deviceModel"] ?? "ring-doorbell:HOMEos")
            sessionCreated = true
            sessionCreatedAt = Date()
        }
        return session
    }

    private func ensureFreshSession() async throws -> RingStoredSession {
        if storedSession == nil {
            storedSession = try await loadSession()
        }
        guard let session = storedSession else {
            suspendPollingForReauthentication()
            publishHealth(AdapterHealth(state: .needsAuthentication, message: "Ring username/password or refresh token is required"))
            throw HomeCoreError.notConfigured("Ring credentials are missing")
        }
        guard session.tokens.refreshDue(at: Date()) else { return session }
        return try await refreshStoredSession()
    }

    private func refreshStoredSession(force: Bool = false, supersedingUnauthorizedAccessToken: String? = nil) async throws -> RingStoredSession {
        let epoch = credentialEpoch
        guard let session = storedSession else { throw RingError.missingSession }
        if !force && !session.tokens.refreshDue(at: Date()) { return session }

        await refreshSemaphore.wait()
        do {
            guard credentialEpoch == epoch else {
                throw RingError.reauthenticationRequired
            }
            var current = storedSession ?? session
            if let supersededAccessToken = supersedingUnauthorizedAccessToken,
               current.tokens.accessToken != supersededAccessToken,
               !current.tokens.refreshDue(at: Date()) {
                await refreshSemaphore.signal()
                return current
            }
            if !force && !current.tokens.refreshDue(at: Date()) {
                await refreshSemaphore.signal()
                return current
            }
            do {
                let tokens = try await client.refresh(refreshToken: current.tokens.refreshToken, hardwareID: current.hardwareID)
                current.tokens = tokens
                try await persist(session: current, expectedEpoch: epoch)
                sessionCreated = false
                sessionCreatedAt = nil
            } catch RingError.reauthenticationRequired {
                suspendPollingForReauthentication()
                publishHealth(AdapterHealth(state: .needsAuthentication, message: RingError.reauthenticationRequired.description))
                throw RingError.reauthenticationRequired
            }
            await refreshSemaphore.signal()
            return current
        } catch {
            await refreshSemaphore.signal()
            throw error
        }
    }

    private func persist(session: RingStoredSession, expectedEpoch: Int) async throws {
        guard credentialEpoch == expectedEpoch else { throw RingError.reauthenticationRequired }
        storedSession = session
        try await credentialStore.setValue(session, for: credentialKey())
    }

    private func loadSession() async throws -> RingStoredSession? {
        try await credentialStore.value(for: credentialKey(), as: RingStoredSession.self)
    }

    private func credentialKey() -> CredentialKey {
        CredentialKey(rawValue: "homeos.ring.\(integrationID.rawValue).session")
    }

    private func startPollingIfNeeded() {
        pollingTask?.cancel()
        let interval = pollInterval
        let initialDelay = nextPollNotBefore.map { max(0.1, $0.timeIntervalSinceNow) } ?? interval
        pollingTask = Task { [weak self] in
            var delay = initialDelay
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                delay = await self.pollTick()
            }
        }
    }

    func pollTick() async -> TimeInterval {
        guard started else { return pollInterval }
        do {
            let outcome = try await refreshAllWithEventOutcome()
            return publishEventHistoryOutcomeHealth(outcome) ?? pollInterval
        } catch {
            let retryDelay = scheduleNextPollRetry(after: retryDelay(for: [error]))
            let state: AdapterHealthState = isAuthenticationFailure(error) ? .needsAuthentication : .offline
            if state == .needsAuthentication {
                suspendPollingForReauthentication()
            }
            publishHealth(AdapterHealth(state: state, message: redactedErrorMessage(error), retryAt: state == .offline ? nextPollNotBefore : nil))
            return retryDelay
        }
    }

    private func publishEventHistoryOutcomeHealth(_ outcome: (eligibleCount: Int, failures: [Error])) -> TimeInterval? {
        if outcome.failures.isEmpty {
            nextPollNotBefore = nil
            publishPolledReadyHealth()
            return nil
        }
        return publishEventHistoryFailureHealth(outcome)
    }

    private func publishEventHistoryFailureHealth(_ outcome: (eligibleCount: Int, failures: [Error])) -> TimeInterval {
        let retryDelay = scheduleNextPollRetry(after: retryDelay(for: outcome.failures))
        let authenticationFailure = outcome.failures.contains(where: isAuthenticationFailure)
        let state: AdapterHealthState = authenticationFailure ? .needsAuthentication : .degraded
        if authenticationFailure {
            suspendPollingForReauthentication()
        }
        let scope = outcome.failures.count == outcome.eligibleCount ? "Ring event history is unavailable" : "Some Ring event history failed"
        publishHealth(AdapterHealth(
            state: state,
            message: "\(scope); device state remains available.",
            retryAt: state == .degraded ? nextPollNotBefore : nil,
            affectedCapabilities: [.motionEvents, .dingEvents]
        ))
        return retryDelay
    }

    private func scheduleNextPollRetry(after delay: TimeInterval) -> TimeInterval {
        let now = Date()
        let proposed = now.addingTimeInterval(delay)
        let deadline = max(proposed, nextPollNotBefore ?? proposed)
        nextPollNotBefore = deadline
        return max(0.1, deadline.timeIntervalSince(now))
    }

    private func retryDelay(for errors: [Error]) -> TimeInterval {
        errors.map { error in
            if case RingError.rateLimited(let retryAfterSeconds) = error, let retryAfterSeconds {
                return max(1, TimeInterval(retryAfterSeconds))
            }
            return 30.0
        }.max() ?? 30
    }

    /// A healthy inventory/history poll is a healthy adapter, not a
    /// degradation. Live view is an on-demand feature with its own status and
    /// must never make healthy polling look broken.
    private func publishPolledReadyHealth() {
        publishHealth(AdapterHealth(state: .ready, message: nil))
    }

    private func suspendPollingForReauthentication() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    private func publishHealth(_ health: AdapterHealth) {
        healthBroadcaster.publish(health)
    }

    private func publishDiagnostic(_ summary: String, error: Error) async {
        eventBroadcaster.publish(.homeEvent(HomeEvent(kind: .diagnostic, integrationID: integrationID, summary: summary, payload: ["error": .string(redactedErrorMessage(error))])))
    }

    private func isAuthenticationFailure(_ error: Error) -> Bool {
        if let ringError = error as? RingError {
            switch ringError {
            case .missingSession, .invalidUsernameOrPassword, .invalidOneTimeCode, .reauthenticationRequired, .unauthorized:
                return true
            default:
                return false
            }
        }
        return false
    }

    private func redactedErrorMessage(_ error: Error) -> String {
        var message = String(describing: error)
        for secret in [
            storedSession?.tokens.accessToken,
            storedSession?.tokens.refreshToken,
            storedSession?.username,
            pendingUsername,
            pendingPassword
        ].compactMap({ $0 }) where !secret.isEmpty {
            message = message.replacingOccurrences(of: secret, with: "<redacted>")
        }
        return SensitiveTextSanitizer.sanitize(message)
    }

    private func semanticallyEquivalent(_ lhs: Device, _ rhs: Device) -> Bool {
        lhs.name == rhs.name && lhs.capabilities == rhs.capabilities && lhs.state.values == rhs.state.values && lhs.connectivity == rhs.connectivity
    }
}
