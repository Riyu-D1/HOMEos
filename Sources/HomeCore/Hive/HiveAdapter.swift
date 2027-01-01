import Foundation
import BigInt

struct HiveDeviceContext: Sendable {
    var device: Device
    var productID: String
    var productType: String
    var linkedDeviceID: String?
    var product: JSONValue
    var temperatureUnit: String
    var accountTimeZoneIdentifier: String
}

public actor HiveAdapter: IntegrationAdapter, InteractiveAuthenticatingAdapter, SigningOutAdapter, HiveSchedulingAdapter, HiveHolidayModeAdapter {
    public typealias Sleep = @Sendable (TimeInterval) async -> Void

    public let integrationID: IntegrationID
    public let kind: IntegrationKind = .hive
    public var isStarted: Bool { started }
    public var healthSnapshot: AdapterHealth { healthBroadcaster.health() }
    var isPollingActive: Bool { pollingTask != nil }

    private let instance: IntegrationInstance
    private let credentialStore: any CredentialStore
    private let httpClient: any HTTPClient
    private let configurationProviderOverride: HiveAuthService.ConfigurationProvider?
    private let dateProvider: @Sendable () -> Date
    private let sleep: Sleep
    private let requestedSmallA: BigUInt?
    private let pollInterval: TimeInterval
    private let eventBroadcaster = AdapterEventBroadcaster()
    private let healthBroadcaster = AdapterHealthBroadcaster(initial: .notConfigured)
    private let refreshSemaphore = AsyncSemaphore(value: 1)
    private var credentialEpoch = 0
    private var authenticationEpoch: Int?
    private let fetchSemaphore = AsyncSemaphore(value: 1)

    private var pendingAuthService: HiveAuthService?
    private var storedSession: HiveStoredSession?
    private var pendingChallenge: JSONValue?
    private var pendingPassword: String?
    private var contexts: [DeviceID: HiveDeviceContext] = [:]
    private var accountTemperatureUnit = "C"
    private var pollingTask: Task<Void, Never>?
    private var lastWholeHomeFetchAt: Date?
    private var started = false

    public init(
        instance: IntegrationInstance,
        credentialStore: any CredentialStore,
        httpClient: any HTTPClient = URLSessionHTTPClient()
    ) {
        self.init(
            instance: instance,
            credentialStore: credentialStore,
            httpClient: httpClient,
            configurationProvider: nil,
            dateProvider: Date.init,
            sleep: { seconds in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            },
            requestedSmallA: nil,
            pollInterval: 120
        )
    }

    init(
        instance: IntegrationInstance,
        credentialStore: any CredentialStore,
        httpClient: any HTTPClient,
        configurationProvider: HiveAuthService.ConfigurationProvider?,
        dateProvider: @escaping @Sendable () -> Date,
        sleep: @escaping Sleep,
        requestedSmallA: BigUInt?,
        pollInterval: TimeInterval
    ) {
        self.instance = instance
        self.integrationID = instance.id
        self.credentialStore = credentialStore
        self.httpClient = httpClient
        self.configurationProviderOverride = configurationProvider
        self.dateProvider = dateProvider
        self.sleep = sleep
        self.requestedSmallA = requestedSmallA
        self.pollInterval = pollInterval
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
        guard let session = storedSession else {
            started = false
            publishHealth(AdapterHealth(state: .needsAuthentication, message: "Hive username and password are required"))
            return
        }
        publishHealth(AdapterHealth(state: .authenticating, message: "Connecting to Hive"))
        do {
            _ = try await makeAuthService(session: session)
            _ = try await discoverDevices()
            publishHealth(AdapterHealth(state: .ready))
            startPollingIfNeeded()
        } catch {
            started = false
            let state: AdapterHealthState = isAuthenticationFailure(error) ? .needsAuthentication : .offline
            publishHealth(AdapterHealth(state: state, message: redactedErrorMessage(error), retryAt: state == .offline ? dateProvider().addingTimeInterval(30) : nil))
            throw error
        }
    }

    public func stop() async {
        started = false
        pollingTask?.cancel()
        pollingTask = nil
    }

    public func discoverDevices() async throws -> [Device] {
        try await fetchWholeHome(force: true)
    }

    public func refreshAll() async throws {
        _ = try await fetchWholeHome(force: false)
    }

    public func refresh(deviceID: DeviceID) async throws {
        guard contexts[deviceID] != nil else {
            throw HomeCoreError.deviceUnavailable("Unknown Hive device \(deviceID.rawValue)")
        }
        _ = try await fetchWholeHome(force: false)
    }

    public func execute(_ command: DeviceCommand, on deviceID: DeviceID) async throws -> CommandResult {
        guard let context = contexts[deviceID] else {
            throw HomeCoreError.deviceUnavailable("Unknown Hive device \(deviceID.rawValue)")
        }
        try context.device.validate(command)
        guard context.device.connectivity == .online else {
            throw HomeCoreError.deviceUnavailable("Hive device \(deviceID.rawValue) is offline")
        }
        if (command == .stopHeatingBoost || command == .stopHotWaterBoost) && !boostIsActive(context.product) {
            return CommandResult(deviceID: deviceID, command: command, status: .rejected, message: "Boost is not active")
        }
        let fields = try commandFields(command, context: context)
        try await postState(fields: fields.mapValues { .string($0) }, context: context)

        var refreshed = false
        var message: String?
        do {
            _ = try await fetchWholeHome(force: true)
            refreshed = true
        } catch {
            message = "Command accepted but verification refresh failed: \(redactedErrorMessage(error))"
        }
        return CommandResult(deviceID: deviceID, command: command, status: .completed, refreshPerformed: refreshed, message: message)
    }

    @discardableResult
    public func refreshScheduleData() async throws -> [Device] {
        try await fetchWholeHome(force: true)
    }

    public func heatingSchedule(deviceID: DeviceID) async throws -> HiveWeeklySchedule {
        try schedule(deviceID: deviceID, kind: .heating, supportedProductTypes: ["heating", "trvcontrol"])
    }

    public func hotWaterSchedule(deviceID: DeviceID) async throws -> HiveWeeklySchedule {
        try schedule(deviceID: deviceID, kind: .hotWater, supportedProductTypes: ["hotwater"])
    }

    @discardableResult
    public func replaceHeatingSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule) async throws -> Device {
        try await replaceSchedule(deviceID: deviceID, schedule: schedule, kind: .heating, supportedProductTypes: ["heating", "trvcontrol"])
    }

    @discardableResult
    public func replaceHotWaterSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule) async throws -> Device {
        try await replaceSchedule(deviceID: deviceID, schedule: schedule, kind: .hotWater, supportedProductTypes: ["hotwater"])
    }

    @discardableResult
    public func replaceHeatingSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule, expectedOriginal: HiveWeeklySchedule) async throws -> Device {
        try await replaceSchedule(deviceID: deviceID, schedule: schedule, kind: .heating, supportedProductTypes: ["heating", "trvcontrol"], expectedOriginal: expectedOriginal)
    }

    @discardableResult
    public func replaceHotWaterSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule, expectedOriginal: HiveWeeklySchedule) async throws -> Device {
        try await replaceSchedule(deviceID: deviceID, schedule: schedule, kind: .hotWater, supportedProductTypes: ["hotwater"], expectedOriginal: expectedOriginal)
    }

    public func holidayMode() async throws -> HiveHolidayMode {
        try await ensureAccountTemperatureUnitLoaded()
        let response = try await authorizedHolidayRequest { client, idToken in
            try await client.getHolidayMode(idToken: idToken)
        }
        return try HiveHolidayModeCodec.decode(response, temperatureUnit: holidayTemperatureUnit)
    }

    public func scheduleHolidayMode(startsAt: Date, endsAt: Date, temperatureCelsius: Double) async throws {
        // Reuse the value model's validation. Upstream live evidence shows Hive itself
        // accepts a past start, so HOMEos validates ordering/range but does not invent
        // an additional start-must-be-future rule.
        _ = try HiveHolidayMode.scheduled(startsAt: startsAt, endsAt: endsAt, temperatureCelsius: temperatureCelsius)
        try await ensureAccountTemperatureUnitLoaded()
        let startMilliseconds = HiveHolidayModeCodec.epochMilliseconds(for: startsAt)
        let endMilliseconds = HiveHolidayModeCodec.epochMilliseconds(for: endsAt)
        let wireTemperature = HiveHolidayModeCodec.celsiusToHiveWireTemperature(temperatureCelsius, unit: holidayTemperatureUnit)
        _ = try await authorizedHolidayRequest { client, idToken in
            try await client.setHolidayMode(
                idToken: idToken,
                startMilliseconds: startMilliseconds,
                endMilliseconds: endMilliseconds,
                temperature: wireTemperature
            )
        }
        _ = try await fetchWholeHome(force: true)
        let verified = try await holidayMode()
        guard verified.enabled || verified.active,
              let verifiedStartsAt = verified.startsAt,
              let verifiedEndsAt = verified.endsAt,
              HiveHolidayModeCodec.epochMilliseconds(for: verifiedStartsAt) == startMilliseconds,
              HiveHolidayModeCodec.epochMilliseconds(for: verifiedEndsAt) == endMilliseconds,
              let verifiedTemperature = verified.temperatureCelsius,
              abs(verifiedTemperature - temperatureCelsius) <= 0.01 else {
            throw HiveError.api("Hive accepted the holiday-mode write but verification did not match")
        }
    }

    public func cancelHolidayMode() async throws {
        _ = try await authorizedHolidayRequest { client, idToken in
            try await client.cancelHolidayMode(idToken: idToken)
        }
        _ = try await fetchWholeHome(force: true)
        let verified = try await holidayMode()
        guard !verified.enabled && !verified.active else {
            throw HiveError.api("Hive accepted the holiday-mode cancellation but verification did not match")
        }
    }

    public func beginAuthentication(_ input: AuthenticationInput) async throws -> AuthenticationContinuation {
        guard case .usernamePassword(let username, let password) = input else {
            return .needsPassword(prompt: "Enter the Hive account username and password")
        }
        credentialEpoch += 1
        let epoch = credentialEpoch
        // Any earlier pending attempt is superseded; clear its secrets first.
        await clearPendingAuthenticationState(clearEpoch: false)
        authenticationEpoch = epoch
        let normalizedUsername = username.lowercased()
        publishHealth(AdapterHealth(state: .authenticating, message: "Authenticating with Hive"))
        pendingPassword = password
        do {
            let service = try await makeAuthService(username: normalizedUsername, password: password, deviceCredentials: nil, accessToken: nil)
            pendingAuthService = service
            let result = try await service.login()
            return try await handleLoginResult(result, username: normalizedUsername, password: password, epoch: epoch, service: service)
        } catch {
            let message = redactedErrorMessage(error).replacingOccurrences(of: password, with: "<redacted>")
            if authenticationEpoch == epoch {
                await clearPendingAuthenticationState()
                publishHealth(AdapterHealth(state: .needsAuthentication, message: message))
            }
            return .failed(message: message)
        }
    }

    /// Clears pending Cognito/SRP challenge, password and cached auth-service
    /// secrets so terminal failures, cancellation and sign-out leave nothing
    /// sensitive in memory.
    private func clearPendingAuthenticationState(clearEpoch: Bool = true) async {
        pendingChallenge = nil
        pendingPassword = nil
        if let service = pendingAuthService {
            await service.clearPendingSecrets()
        }
        pendingAuthService = nil
        if clearEpoch {
            authenticationEpoch = nil
        }
    }

    public func continueAuthentication(_ input: AuthenticationInput) async throws -> AuthenticationContinuation {
        guard case .oneTimeCode(let code) = input else {
            return .needsOneTimeCode(prompt: "Enter the Hive verification code")
        }
        guard let challenge = pendingChallenge, let service = pendingAuthService, let epoch = authenticationEpoch else {
            await clearPendingAuthenticationState()
            return .failed(message: "Hive authentication session expired; start again")
        }
        do {
            let result = try await service.sms2FA(code: code, challengeResult: challenge)
            return try await handleLoginResult(result, username: await service.username, password: pendingPassword, epoch: epoch, service: service)
        } catch {
            let message = redactedErrorMessage(error).replacingOccurrences(of: code, with: "<redacted>")
            if authenticationEpoch == epoch {
                await clearPendingAuthenticationState()
                publishHealth(AdapterHealth(state: .needsAuthentication, message: message))
            }
            return .failed(message: message)
        }
    }

    public func cancelAuthentication() async {
        credentialEpoch += 1
        await clearPendingAuthenticationState()
        publishHealth(AdapterHealth(state: .needsAuthentication, message: "Hive authentication was cancelled"))
    }

    public func signOut() async throws {
        try await signOut(forgetDevice: true)
    }

    public func signOut(forgetDevice: Bool = true) async throws {
        credentialEpoch += 1
        authenticationEpoch = nil
        pollingTask?.cancel()
        pollingTask = nil
        started = false
        if storedSession == nil {
            storedSession = try await loadSession()
        }
        var forgetError: Error?
        if forgetDevice, let session = storedSession, let device = session.deviceCredentials {
            do {
                let service = try await makeAuthService(session: session)
                try await service.forgetDevice(accessToken: session.tokens.accessToken, deviceKey: device.deviceKey)
            } catch {
                forgetError = error
            }
        }
        storedSession = nil
        await clearPendingAuthenticationState()
        contexts = [:]
        accountTemperatureUnit = "C"
        lastWholeHomeFetchAt = nil
        let emptySession: HiveStoredSession? = nil
        try await credentialStore.setValue(emptySession, for: credentialKey())
        publishHealth(.notConfigured)
        if let forgetError { throw forgetError }
    }

    private func handleLoginResult(_ result: JSONValue, username: String, password: String?, epoch: Int, service: HiveAuthService) async throws -> AuthenticationContinuation {
        if result["AuthenticationResult"] != nil {
            let existingRefresh = storedSession?.tokens.refreshToken
            var session = try tokenSetSession(from: result, username: username, password: password, existingRefreshToken: existingRefresh)
            if result["AuthenticationResult"]?["NewDeviceMetadata"] != nil {
                session.deviceCredentials = try await service.registerDevice(deviceName: ProcessInfo.processInfo.hostName)
            } else if let existing = storedSession?.deviceCredentials {
                session.deviceCredentials = existing
            }
            try await persist(session: session, expectedEpoch: epoch)
            await clearPendingAuthenticationState()
            publishHealth(AdapterHealth(state: .ready))
            if started {
                startPollingIfNeeded()
            }
            return .authenticated
        }

        switch result["ChallengeName"]?.stringValue {
        case "SMS_MFA":
            pendingChallenge = result
            publishHealth(AdapterHealth(state: .needsAuthentication, message: "Hive verification code required"))
            return .needsOneTimeCode(prompt: "Enter the Hive SMS verification code")
        case "DEVICE_SRP_AUTH":
            let final = try await completeDeviceLogin(service: service)
            return try await handleLoginResult(final, username: username, password: password, epoch: epoch, service: service)
        case .some(let challenge):
            let message = "Unsupported Hive authentication challenge \(challenge)"
            await clearPendingAuthenticationState()
            publishHealth(AdapterHealth(state: .needsAuthentication, message: message))
            return .failed(message: message)
        case .none:
            let message = "Hive authentication did not return tokens or a supported challenge"
            await clearPendingAuthenticationState()
            publishHealth(AdapterHealth(state: .needsAuthentication, message: message))
            return .failed(message: message)
        }
    }

    private func completeDeviceLogin(service: HiveAuthService) async throws -> JSONValue {
        let deviceIsRemembered = try await service.isDeviceRegistered()
        guard deviceIsRemembered else {
            throw HiveError.invalidDeviceAuthentication
        }
        let result = try await service.deviceLogin()
        if result["ChallengeName"]?.stringValue == "SMS_MFA" {
            throw HiveError.reauthenticationRequired
        }
        return result
    }

    private func fetchWholeHome(force: Bool) async throws -> [Device] {
        if !force, let lastWholeHomeFetchAt, dateProvider().timeIntervalSince(lastWholeHomeFetchAt) < pollInterval, !contexts.isEmpty {
            return contexts.values.map(\.device).sorted { $0.id.rawValue < $1.id.rawValue }
        }

        await fetchSemaphore.wait()
        do {
            if !force, let lastWholeHomeFetchAt, dateProvider().timeIntervalSince(lastWholeHomeFetchAt) < pollInterval, !contexts.isEmpty {
                await fetchSemaphore.signal()
                return contexts.values.map(\.device).sorted { $0.id.rawValue < $1.id.rawValue }
            }
            let devices = try await performWholeHomeFetch()
            await fetchSemaphore.signal()
            return devices
        } catch {
            markDevicesStale()
            await fetchSemaphore.signal()
            throw error
        }
    }

    private func performWholeHomeFetch() async throws -> [Device] {
        let epoch = credentialEpoch
        let session = try await ensureFreshSession()
        let response: JSONValue
        do {
            response = try await apiClient().getAll(idToken: session.tokens.idToken)
        } catch HiveError.unauthorized {
            try await retryLogin(expectedEpoch: epoch)
            response = try await fetchAfterRelogin()
        }

        let productCount = response["products"]?.arrayValue?.count ?? 0
        let deviceCount = response["devices"]?.arrayValue?.count ?? 0
        guard productCount > 0, deviceCount > 0 else {
            throw HiveError.reauthenticationRequired
        }
        accountTemperatureUnit = response["user"]?["temperatureUnit"]?.stringValue ?? "C"
        let accountTimeZoneIdentifier = response["user"]?["timezone"]?.stringValue ?? TimeZone.current.identifier
        let mapped = HiveDeviceMapper.devices(from: response, integrationID: integrationID)
        if mapped.isEmpty {
            contexts = [:]
            lastWholeHomeFetchAt = dateProvider()
            eventBroadcaster.publish(.devicesChanged([]))
            return []
        }

        var devices: [Device] = []
        var newContexts: [DeviceID: HiveDeviceContext] = [:]
        for item in mapped {
            guard let productID = item.device.metadata["hive.productID"], let product = response["products"]?.arrayValue?.first(where: { $0["id"]?.stringValue == productID }) else {
                continue
            }
            var device = item.device
            device.roomID = contexts[device.id]?.device.roomID
            let observed = dateProvider()
            // Observation time is recorded on every successful fetch; `updatedAt`
            // remains the last-changed time so unchanged polls keep their age.
            device.state.observedAt = observed
            device.state.isStale = false
            if let previous = contexts[device.id]?.device, semanticallyEquivalent(device, previous) {
                device.state.updatedAt = previous.state.updatedAt
            } else {
                device.state.updatedAt = observed
            }
            let context = HiveDeviceContext(
                device: device,
                productID: item.productID,
                productType: item.productType,
                linkedDeviceID: item.linkedDeviceID,
                product: product,
                temperatureUnit: item.temperatureUnit,
                accountTimeZoneIdentifier: accountTimeZoneIdentifier
            )
            newContexts[device.id] = context
            devices.append(device)
        }
        let previousContexts = contexts
        contexts = newContexts
        lastWholeHomeFetchAt = dateProvider()
        publishDeviceChanges(devices: devices, previousContexts: previousContexts)
        return devices.sorted { $0.id.rawValue < $1.id.rawValue }
    }

    private func fetchAfterRelogin() async throws -> JSONValue {
        for delay in [0.0, 5.0, 10.0] {
            if delay > 0 { await sleep(delay) }
            do {
                let session = try await ensureFreshSession()
                return try await apiClient().getAll(idToken: session.tokens.idToken)
            } catch HiveError.unauthorized {
                continue
            }
        }
        throw HiveError.reauthenticationRequired
    }

    private func ensureFreshSession() async throws -> HiveStoredSession {
        let epoch = credentialEpoch
        guard let session = storedSession else {
            suspendPollingForReauthentication()
            publishHealth(AdapterHealth(state: .needsAuthentication, message: "Hive username and password are required"))
            throw HomeCoreError.notConfigured("Hive credentials are missing")
        }
        guard session.tokens.refreshDue(at: dateProvider()) else { return session }

        await refreshSemaphore.wait()
        do {
            // Exactly one release per acquisition: every throw below reaches
            // the outer catch, which is the only signal on the error path.
            guard credentialEpoch == epoch else {
                throw HiveError.reauthenticationRequired
            }
            var current = storedSession ?? session
            if !current.tokens.refreshDue(at: dateProvider()) {
                await refreshSemaphore.signal()
                return current
            }
            do {
                let service = try await makeAuthService(session: current)
                let result = try await service.refreshToken(current.tokens.refreshToken)
                let refreshed = try tokenSetSession(from: result, username: current.username, password: current.password, existingRefreshToken: current.tokens.refreshToken, deviceCredentials: current.deviceCredentials)
                try await persist(session: refreshed, expectedEpoch: epoch)
                current = refreshed
            } catch HiveError.refreshTokenExpired, HiveError.invalidPassword {
                try await retryLogin(expectedEpoch: epoch)
                guard let refreshed = storedSession else { throw HiveError.reauthenticationRequired }
                current = refreshed
            }
            await refreshSemaphore.signal()
            return current
        } catch {
            await refreshSemaphore.signal()
            throw error
        }
    }

    private func retryLogin(expectedEpoch: Int) async throws {
        guard let session = storedSession else { throw HiveError.reauthenticationRequired }
        var lastError: Error?
        for delay in [0.0, 5.0, 10.0] {
            if delay > 0 { await sleep(delay) }
            do {
                let service = try await makeAuthService(session: session)
                let result = try await service.login()
                if result["ChallengeName"]?.stringValue == "SMS_MFA" {
                    throw HiveError.reauthenticationRequired
                }
                var finalResult = result
                if result["ChallengeName"]?.stringValue == "DEVICE_SRP_AUTH" {
                    finalResult = try await completeDeviceLogin(service: service)
                }
                if finalResult["AuthenticationResult"] != nil {
                    let refreshed = try tokenSetSession(from: finalResult, username: session.username, password: session.password, existingRefreshToken: session.tokens.refreshToken, deviceCredentials: session.deviceCredentials)
                    try await persist(session: refreshed, expectedEpoch: expectedEpoch)
                    return
                }
                throw HiveError.missingAuthenticationResult
            } catch HiveError.invalidUsername, HiveError.invalidPassword, HiveError.invalidDeviceAuthentication, HiveError.reauthenticationRequired {
                suspendPollingForReauthentication()
                publishHealth(AdapterHealth(state: .needsAuthentication, message: redactedErrorMessage(HiveError.reauthenticationRequired)))
                throw HiveError.reauthenticationRequired
            } catch {
                lastError = error
            }
        }
        if let lastError {
            throw lastError
        }
        suspendPollingForReauthentication()
        publishHealth(AdapterHealth(state: .needsAuthentication, message: redactedErrorMessage(HiveError.reauthenticationRequired)))
        throw HiveError.reauthenticationRequired
    }

    private func tokenSetSession(from result: JSONValue, username: String, password: String?, existingRefreshToken: String?, deviceCredentials: HiveDeviceCredentials? = nil) throws -> HiveStoredSession {
        guard let authentication = result["AuthenticationResult"],
              let idToken = authentication["IdToken"]?.stringValue,
              let accessToken = authentication["AccessToken"]?.stringValue,
              let expiresIn = authentication["ExpiresIn"]?.doubleValue else {
            throw HiveError.missingAuthenticationResult
        }
        guard let refreshToken = authentication["RefreshToken"]?.stringValue ?? existingRefreshToken else {
            throw HiveError.missingAuthenticationResult
        }
        let resolvedPassword = password ?? storedSession?.password ?? ""
        guard !resolvedPassword.isEmpty else { throw HiveError.missingSession }
        return HiveStoredSession(
            username: username,
            password: resolvedPassword,
            tokens: HiveTokenSet(idToken: idToken, accessToken: accessToken, refreshToken: refreshToken, expiresIn: expiresIn, createdAt: dateProvider()),
            deviceCredentials: deviceCredentials ?? storedSession?.deviceCredentials
        )
    }

    private func schedule(deviceID: DeviceID, kind: HiveScheduleKind, supportedProductTypes: Set<String>) throws -> HiveWeeklySchedule {
        guard let context = contexts[deviceID] else {
            throw HomeCoreError.deviceUnavailable("Unknown Hive device \(deviceID.rawValue)")
        }
        guard supportedProductTypes.contains(context.productType) else {
            throw HomeCoreError.unsupported("Hive device \(deviceID.rawValue) does not expose a \(kind.rawValue) schedule")
        }
        return try HiveScheduleCodec.decode(
            product: context.product,
            kind: kind,
            temperatureUnit: context.temperatureUnit,
            timeZoneIdentifier: context.accountTimeZoneIdentifier
        )
    }

    private func replaceSchedule(deviceID: DeviceID, schedule: HiveWeeklySchedule, kind: HiveScheduleKind, supportedProductTypes: Set<String>, expectedOriginal: HiveWeeklySchedule? = nil) async throws -> Device {
        // A destructive whole-week replacement must validate against current
        // product context, not a recently coalesced poll snapshot. The write
        // path therefore performs its own forced cloud read before validation
        // and another forced read afterwards for exact verification.
        _ = try await fetchWholeHome(force: true)
        guard let context = contexts[deviceID] else {
            throw HomeCoreError.deviceUnavailable("Unknown Hive device \(deviceID.rawValue)")
        }
        guard supportedProductTypes.contains(context.productType) else {
            throw HomeCoreError.unsupported("Hive device \(deviceID.rawValue) does not expose a \(kind.rawValue) schedule")
        }
        guard context.device.connectivity == .online else {
            throw HomeCoreError.deviceUnavailable("Hive device \(deviceID.rawValue) is offline")
        }
        let normalized = try schedule.validated()
        guard normalized.kind == kind else {
            throw HiveScheduleValidationError.wrongScheduleKind(expected: kind, actual: normalized.kind)
        }
        if let expectedOriginal {
            // Reject the whole-week replacement if Hive changed the schedule
            // while the user was editing, so earlier edits elsewhere are never
            // silently overwritten.
            let original = try expectedOriginal.validated()
            guard original.kind == kind else {
                throw HiveScheduleValidationError.wrongScheduleKind(expected: kind, actual: original.kind)
            }
            let current = try self.schedule(deviceID: deviceID, kind: kind, supportedProductTypes: supportedProductTypes)
            guard try current.validated() == original else {
                throw HiveScheduleConflictError()
            }
        }
        if kind == .heating {
            try validateHeatingScheduleTemperatures(normalized, context: context)
        }
        let wireSchedule = try HiveScheduleCodec.wireObject(schedule: normalized, temperatureUnit: context.temperatureUnit)
        try await postState(fields: ["schedule": wireSchedule], context: context)
        _ = try await fetchWholeHome(force: true)
        guard let refreshedContext = contexts[deviceID],
              let storedWireSchedule = try? HiveScheduleCodec.normalizedWireObject(product: refreshedContext.product, kind: kind),
              storedWireSchedule == wireSchedule else {
            throw HiveError.api("Hive accepted the schedule write but verification did not match")
        }
        return refreshedContext.device
    }

    private func validateHeatingScheduleTemperatures(_ schedule: HiveWeeklySchedule, context: HiveDeviceContext) throws {
        guard case .thermostat(let thermostat)? = context.device.capability(.thermostat) else { return }
        for day in HiveScheduleDay.allCases {
            for slot in schedule.days[day] ?? [] {
                guard case .heating(let targetCelsius) = slot.value else { continue }
                guard targetCelsius >= thermostat.minimumCelsius && targetCelsius <= thermostat.maximumCelsius else {
                    throw CommandValidationError.invalidValue("Hive heating schedule target must be \(trimmedNumber(thermostat.minimumCelsius))...\(trimmedNumber(thermostat.maximumCelsius)) °C")
                }
            }
        }
    }

    private var holidayTemperatureUnit: String {
        contexts.values.first?.temperatureUnit ?? accountTemperatureUnit
    }

    private func ensureAccountTemperatureUnitLoaded() async throws {
        if storedSession == nil {
            // Adapter operations normally happen after start(), but holiday mode is
            // account-level and can be useful immediately after restoration/login.
            // Load the persisted session with the same epoch protection as other
            // credential mutations rather than silently using the Celsius fallback.
            let epoch = credentialEpoch
            let loadedSession = try await loadSession()
            guard credentialEpoch == epoch else { throw HiveError.reauthenticationRequired }
            storedSession = loadedSession
        }
        guard lastWholeHomeFetchAt == nil else { return }
        _ = try await fetchWholeHome(force: true)
    }

    private func authorizedHolidayRequest(_ operation: @Sendable (HiveAPIClient, String) async throws -> JSONValue) async throws -> JSONValue {
        let epoch = credentialEpoch
        let session = try await ensureFreshSession()
        do {
            return try await operation(apiClient(), session.tokens.idToken)
        } catch HiveError.unauthorized {
            try await retryLogin(expectedEpoch: epoch)
            let refreshedSession = try await ensureFreshSession()
            return try await operation(apiClient(), refreshedSession.tokens.idToken)
        }
    }

    private func postState(fields: [String: JSONValue], context: HiveDeviceContext) async throws {
        let epoch = credentialEpoch
        let session = try await ensureFreshSession()
        do {
            _ = try await apiClient().setStateJSON(
                idToken: session.tokens.idToken,
                nodeType: context.productType,
                nodeID: context.productID,
                fields: fields
            )
        } catch HiveError.unauthorized {
            try await retryLogin(expectedEpoch: epoch)
            let refreshedSession = try await ensureFreshSession()
            _ = try await apiClient().setStateJSON(
                idToken: refreshedSession.tokens.idToken,
                nodeType: context.productType,
                nodeID: context.productID,
                fields: fields
            )
        }
    }

    private func commandFields(_ command: DeviceCommand, context: HiveDeviceContext) throws -> [String: String] {
        switch command {
        case .setPower(let on):
            guard context.productType == "activeplug" || context.productType.hasSuffix("light") else {
                throw CommandValidationError.unsupportedCapability(.power)
            }
            return ["status": on ? "ON" : "OFF"]
        case .setBrightness(let percent):
            return ["status": "ON", "brightness": String(percent)]
        case .setColorHSV(let hue, let saturation, let brightness):
            let value: String
            if let brightness {
                value = String(brightness)
            } else {
                value = statePercentageString(context.product["state"]?["value"])
                    ?? statePercentageString(context.product["state"]?["brightness"])
                    ?? "100"
            }
            return [
                "colourMode": "COLOUR",
                "hue": String(hue),
                "saturation": String(saturation),
                "value": value
            ]
        case .setColorTemperature(let kelvin, let brightness):
            guard brightness == nil else {
                throw CommandValidationError.invalidValue("Hive colour-temperature commands cannot set brightness atomically; send a separate brightness command")
            }
            if context.productType == "colourtuneablelight" {
                return ["colourMode": "WHITE", "colourTemperature": String(kelvin)]
            }
            return ["colourTemperature": String(kelvin)]
        case .setThermostatSetpoint(let celsius):
            return ["target": hiveTemperatureString(celsius, unit: context.temperatureUnit)]
        case .setThermostatMode(let mode):
            return ["mode": hiveThermostatMode(mode)]
        case .startHeatingBoost(let minutes, let targetCelsius):
            return [
                "mode": "BOOST",
                "boost": String(minutes),
                "target": hiveTemperatureString(targetCelsius, unit: context.temperatureUnit)
            ]
        case .stopHeatingBoost:
            let previous = context.product["props"]?["previous"]
            let mode = previous?["mode"]?.stringValue ?? "SCHEDULE"
            if mode == "MANUAL" || mode == "OFF" {
                // Restore the previous target only when Hive actually reported
                // one. Never invent a temperature to replace unknown state.
                var fields = ["mode": mode]
                if let target = previous?["target"]?.doubleValue {
                    fields["target"] = trimmedNumber(target)
                }
                return fields
            }
            return ["mode": mode]
        case .setHeatOnDemand(let enabled):
            guard context.productType == "heating", context.product["props"]?["autoBoost"]?.objectValue != nil else {
                throw CommandValidationError.unsupportedCapability(.heatOnDemand)
            }
            return ["autoBoost": enabled ? "ENABLED" : "DISABLED"]
        case .setHotWaterMode(let mode):
            return ["mode": hiveHotWaterMode(mode)]
        case .startHotWaterBoost(let minutes):
            return ["mode": "BOOST", "boost": String(minutes)]
        case .stopHotWaterBoost:
            let mode = context.product["props"]?["previous"]?["mode"]?.stringValue ?? "OFF"
            return ["mode": mode]
        default:
            throw CommandValidationError.unsupportedCapability(command.capabilityKind)
        }
    }

    private func statePercentageString(_ value: JSONValue?) -> String? {
        if let intValue = value?.intValue {
            return String(intValue)
        }
        return value?.stringValue
    }

    private func boostIsActive(_ product: JSONValue) -> Bool {
        if product["state"]?["mode"]?.stringValue == "BOOST" { return true }
        guard let boost = product["state"]?["boost"], boost != .null else { return false }
        if boost.boolValue == false { return false }
        return true
    }

    private func hiveThermostatMode(_ mode: ThermostatMode) -> String {
        switch mode {
        case .schedule: return "SCHEDULE"
        case .manual, .heat: return "MANUAL"
        case .off: return "OFF"
        }
    }

    private func hiveHotWaterMode(_ mode: HotWaterMode) -> String {
        switch mode {
        case .schedule: return "SCHEDULE"
        case .manual: return "MANUAL"
        case .off: return "OFF"
        }
    }

    private func hiveTemperatureString(_ celsius: Double, unit: String) -> String {
        trimmedNumber(HiveDeviceMapper.celsiusToHiveTemperature(celsius, unit: unit))
    }

    private func trimmedNumber(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded.rounded() == rounded {
            return String(Int(rounded))
        }
        return String(rounded)
    }

    private func makeAuthService(session: HiveStoredSession) async throws -> HiveAuthService {
        try await makeAuthService(username: session.username, password: session.password, deviceCredentials: session.deviceCredentials, accessToken: session.tokens.accessToken)
    }

    private func makeAuthService(username: String, password: String, deviceCredentials: HiveDeviceCredentials?, accessToken: String?) async throws -> HiveAuthService {
        let provider: HiveAuthService.ConfigurationProvider
        if let configurationProviderOverride {
            provider = configurationProviderOverride
        } else {
            let loginProvider = HiveLoginConfigurationProvider(httpClient: httpClient)
            provider = { try await loginProvider.fetch() }
        }
        let service = HiveAuthService(
            username: username,
            password: password,
            deviceCredentials: deviceCredentials,
            httpClient: httpClient,
            configurationProvider: provider,
            dateProvider: dateProvider,
            requestedSmallA: requestedSmallA
        )
        await service.setAccessToken(accessToken)
        return service
    }

    private func markDevicesStale() {
        guard !contexts.isEmpty else { return }
        var changedDevices: [Device] = []
        for (id, var context) in contexts {
            guard !context.device.state.isStale else { continue }
            context.device.state.isStale = true
            contexts[id] = context
            changedDevices.append(context.device)
        }
        for device in changedDevices {
            eventBroadcaster.publish(.deviceStateChanged(device))
        }
    }

    private func publishDeviceChanges(devices: [Device], previousContexts: [DeviceID: HiveDeviceContext]) {
        // Always publish the full authoritative list on a successful fetch,
        // even when no value changed. The controller marks every cached device
        // stale when the app returns to the foreground; only a full reconcile
        // clears that flag for devices whose values happen to be unchanged.
        // `previousContexts` is kept so callers can compare without re-reading
        // the mutated `contexts`.
        _ = previousContexts
        eventBroadcaster.publish(.devicesChanged(devices.sorted { $0.id.rawValue < $1.id.rawValue }))
    }

    private func semanticallyEquivalent(_ lhs: Device, _ rhs: Device) -> Bool {
        var left = lhs
        var right = rhs
        left.state.updatedAt = .distantPast
        right.state.updatedAt = .distantPast
        left.state.observedAt = nil
        right.state.observedAt = nil
        return left == right
    }

    private func apiClient() -> HiveAPIClient {
        HiveAPIClient(httpClient: httpClient)
    }

    private func startPollingIfNeeded() {
        pollingTask?.cancel()
        let interval = pollInterval
        pollingTask = Task { [weak self] in
            var delay = interval
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                let succeeded = await self.pollTick()
                delay = succeeded ? interval : 30
            }
        }
    }

    func pollTick() async -> Bool {
        guard started else { return false }
        do {
            try await refreshAll()
            if contexts.values.contains(where: { $0.device.state.isStale }) {
                publishHealth(AdapterHealth(
                    state: .degraded,
                    message: "Hive heating state may be stale",
                    retryAt: dateProvider().addingTimeInterval(30)
                ))
                return false
            }
            publishHealth(AdapterHealth(state: .ready))
            return true
        } catch {
            let state: AdapterHealthState = isAuthenticationFailure(error) ? .needsAuthentication : .offline
            if state == .needsAuthentication {
                suspendPollingForReauthentication()
            }
            publishHealth(AdapterHealth(state: state, message: redactedErrorMessage(error), retryAt: state == .offline ? dateProvider().addingTimeInterval(30) : nil))
            return false
        }
    }

    private func credentialKey() -> CredentialKey {
        let account = instance.config["account"] ?? "default"
        return .integration(.hive, account: account, kind: "session")
    }

    private func loadSession() async throws -> HiveStoredSession? {
        try await credentialStore.value(for: credentialKey(), as: HiveStoredSession.self)
    }

    private func persist(session: HiveStoredSession, expectedEpoch: Int) async throws {
        guard credentialEpoch == expectedEpoch else { throw HiveError.reauthenticationRequired }
        storedSession = session
        try await credentialStore.setValue(session, for: credentialKey())
    }

    private func suspendPollingForReauthentication() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    private func publishHealth(_ health: AdapterHealth) {
        healthBroadcaster.publish(health)
    }

    private func isAuthenticationFailure(_ error: Error) -> Bool {
        switch error {
        case HiveError.invalidUsername, HiveError.invalidPassword, HiveError.invalidOneTimeCode,
             HiveError.invalidDeviceAuthentication, HiveError.reauthenticationRequired, HiveError.refreshTokenExpired:
            return true
        default:
            return false
        }
    }

    private func redactedErrorMessage(_ error: Error) -> String {
        var message = String(describing: error)
        if let pendingPassword, !pendingPassword.isEmpty {
            message = message.replacingOccurrences(of: pendingPassword, with: "<redacted>")
        }
        message = message.replacingOccurrences(of: #"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#, with: "<redacted>", options: .regularExpression)
        if let session = storedSession {
            if !session.password.isEmpty {
                message = message.replacingOccurrences(of: session.password, with: "<redacted>")
            }
            if !session.username.isEmpty {
                message = message.replacingOccurrences(of: session.username, with: "<redacted>")
            }
            message = message.replacingOccurrences(of: session.tokens.idToken, with: "<redacted>")
            message = message.replacingOccurrences(of: session.tokens.accessToken, with: "<redacted>")
            message = message.replacingOccurrences(of: session.tokens.refreshToken, with: "<redacted>")
            if let device = session.deviceCredentials {
                message = message.replacingOccurrences(of: device.devicePassword, with: "<redacted>")
                message = message.replacingOccurrences(of: device.deviceKey, with: "<redacted>")
                message = message.replacingOccurrences(of: device.deviceGroupKey, with: "<redacted>")
            }
        }
        return SensitiveTextSanitizer.sanitize(message)
    }
}
