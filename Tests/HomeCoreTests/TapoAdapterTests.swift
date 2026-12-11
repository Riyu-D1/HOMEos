import Foundation
import Testing
@testable import HomeCore

actor TapoKlapSmartFixtureDevice {
    private(set) var credentials: TapoCredentials
    let remoteSeed = Data(hexString: "202122232425262728292a2b2c2d2e2f")!
    private var encryptionSession: KlapEncryptionSession?

    private(set) var deviceOn = true
    private(set) var brightness = 73
    private(set) var hue = 210
    private(set) var saturation = 44
    private(set) var colorTemperature = 3000
    private(set) var effectEnabled = false
    private(set) var activeEffectID = "L1"
    private(set) var effectBrightnesses: [String: Int] = ["L1": 33, "FX2": 66]
    private(set) var lastEditedEffectRule: JSONValue?
    private(set) var plaintextMethods: [String] = []
    private var networkFailureEnabled = false
    private var rejectedHosts: Set<String> = []

    init(credentials: TapoCredentials) {
        self.credentials = credentials
    }

    func setNetworkFailureEnabled(_ enabled: Bool) {
        networkFailureEnabled = enabled
    }

    func setCredentials(_ credentials: TapoCredentials) {
        self.credentials = credentials
    }

    func setRejectedHosts(_ hosts: Set<String>) {
        rejectedHosts = hosts
    }

    func handle(_ request: HTTPRequest) throws -> HTTPResponse {
        if networkFailureEnabled {
            throw TapoTransportError.transport("fixture network unavailable")
        }
        switch request.url.path {
        case "/app/handshake1":
            guard let localSeed = request.body, localSeed.count == 16 else {
                return HTTPResponse(statusCode: 400, headers: [:], body: Data())
            }
            let activeCredentials = rejectedHosts.contains(request.url.host ?? "") ? TapoCredentials(username: credentials.username, password: "wrong-fixture-password") : credentials
            let authHash = KlapAuthentication.authHash(credentials: activeCredentials, version: .v2)
            let serverHash = KlapAuthentication.handshake1Hash(localSeed: localSeed, remoteSeed: remoteSeed, authHash: authHash, version: .v2)
            encryptionSession = KlapEncryptionSession(localSeed: localSeed, remoteSeed: remoteSeed, authHash: authHash)
            return HTTPResponse(
                statusCode: 200,
                headers: ["set-cookie": "TP_SESSIONID=smart-fixture;TIMEOUT=86400"],
                body: remoteSeed + serverHash
            )
        case "/app/handshake2":
            return HTTPResponse(statusCode: 200, headers: [:], body: Data())
        case "/app/request":
            guard var session = encryptionSession,
                  let encrypted = request.body,
                  let sequenceString = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "seq" })?.value,
                  let sequence = Int32(sequenceString),
                  let plaintextData = try? session.decrypt(encrypted, sequence: sequence),
                  let plaintext = String(data: plaintextData, encoding: .utf8),
                  let requestJSON = try? JSONValue.decode(string: plaintext) else {
                return HTTPResponse(statusCode: 400, headers: [:], body: Data())
            }
            let responseJSON = response(to: requestJSON)
            let responseData = try responseJSON.encodedData()
            let encryptedResponse = try session.encrypt(responseData)
            encryptionSession = session
            return HTTPResponse(statusCode: 200, headers: [:], body: encryptedResponse.payload)
        default:
            return HTTPResponse(statusCode: 404, headers: [:], body: Data())
        }
    }

    private func response(to request: JSONValue) -> JSONValue {
        guard let method = request["method"]?.stringValue else {
            return .object(["error_code": .number(-1003)])
        }
        if method == "multipleRequest" {
            let requests = request["params"]?["requests"]?.arrayValue ?? []
            var responses: [JSONValue] = []
            for item in requests {
                guard let childMethod = item["method"]?.stringValue else { continue }
                plaintextMethods.append(childMethod)
                var response: [String: JSONValue] = [
                    "method": .string(childMethod),
                    "error_code": .number(0)
                ]
                if let result = perform(childMethod, params: item["params"]) {
                    response["result"] = result
                }
                responses.append(.object(response))
            }
            return .object([
                "error_code": .number(0),
                "result": .object(["responses": .array(responses)])
            ])
        }

        plaintextMethods.append(method)
        var response: [String: JSONValue] = ["error_code": .number(0)]
        if let result = perform(method, params: request["params"]) {
            response["result"] = result
        }
        return .object(response)
    }

    private func perform(_ method: String, params: JSONValue?) -> JSONValue? {
        switch method {
        case "component_nego":
            return .object([
                "component_list": .array([
                    component("device"), component("brightness"), component("color"), component("color_temperature"), component("light_effect")
                ])
            ])
        case "get_device_info":
            return deviceInfo()
        case "get_dynamic_light_effect_rules":
            return effectRulesResponse()
        case "set_device_info":
            applyDeviceInfo(params)
            return nil
        case "edit_dynamic_light_effect_rule":
            guard let params,
                  let id = params["id"]?.stringValue,
                  let brightness = params["color_status_list"]?.arrayValue?.first?.arrayValue?.first?.intValue else {
                return .object(["error_code": .number(-1003)])
            }
            effectBrightnesses[id] = brightness
            lastEditedEffectRule = params
            return nil
        case "set_dynamic_light_effect_rule_enable":
            effectEnabled = params?["enable"]?.boolValue ?? false
            if let id = params?["id"]?.stringValue {
                activeEffectID = id
            }
            return nil
        default:
            return .object([:])
        }
    }

    private func effectRulesResponse() -> JSONValue {
        func rule(_ id: String, sceneName: String) -> JSONValue {
            let brightness = Double(effectBrightnesses[id] ?? 100)
            return .object([
                "id": .string(id),
                "scene_name": .string(sceneName),
                "enable": .bool(effectEnabled && activeEffectID == id),
                "color_status_list": .array([
                    .array([.number(brightness), .number(0), .number(0), .number(2700)]),
                    .array([.number(brightness), .number(321), .number(99), .number(0)])
                ])
            ])
        }
        return .object([
            "current_rule_id": .string(activeEffectID),
            "rule_list": .array([
                rule("L1", sceneName: ""),
                rule("FX2", sceneName: "U3ludGhldGlj")
            ])
        ])
    }

    private func component(_ id: String) -> JSONValue {
        .object(["id": .string(id), "ver_code": .number(1)])
    }

    private func deviceInfo() -> JSONValue {
        .object([
            "device_id": .string("fixture-device-id"),
            "type": .string("SMART.TAPOBULB"),
            "model": .string("L530"),
            "nickname": .string("Rml4dHVyZSBCdWxi"),
            "fw_ver": .string("fixture-fw"),
            "hw_ver": .string("fixture-hw"),
            "device_on": .bool(deviceOn),
            "brightness": .number(Double(brightness)),
            "hue": .number(Double(hue)),
            "saturation": .number(Double(saturation)),
            "color_temp": .number(Double(colorTemperature)),
            "color_temp_range": .array([.number(2500), .number(6500)]),
            "rssi": .number(-55),
            "dynamic_light_effect_enable": .bool(effectEnabled),
            "dynamic_light_effect_id": .string(activeEffectID)
        ])
    }

    private func applyDeviceInfo(_ params: JSONValue?) {
        if let value = params?["device_on"]?.boolValue {
            deviceOn = value
        }
        if let value = params?["brightness"]?.intValue {
            brightness = value
        }
        if let value = params?["hue"]?.intValue {
            hue = value
        }
        if let value = params?["saturation"]?.intValue {
            saturation = value
        }
        if let value = params?["color_temp"]?.intValue {
            colorTemperature = value
        }
    }

}


private actor MutableTapoDiscovery {
    private var endpoints: [TapoDiscoveredDevice]

    init(endpoints: [TapoDiscoveredDevice]) {
        self.endpoints = endpoints
    }

    func setEndpoints(_ endpoints: [TapoDiscoveredDevice]) {
        self.endpoints = endpoints
    }

    func discover() -> [TapoDiscoveredDevice] {
        endpoints
    }
}

private actor BlockingDiscoveryGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var started = false

    func wait() async {
        started = true
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}

private actor TapoRecoveryGate {
    private var enabled = false
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var started = false

    func enable() {
        enabled = true
    }

    func waitIfEnabled() async {
        guard enabled else { return }
        started = true
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func release() {
        enabled = false
        continuation?.resume()
        continuation = nil
    }
}

struct TapoAdapterTests {
    private func makeAdapter(server: TapoKlapSmartFixtureDevice, storedCredentials: TapoCredentials? = nil, deviceType: String = "SMART.TAPOBULB") async throws -> (TapoAdapter, ScriptedHTTPClient) {
        let client = ScriptedHTTPClient { request in
            try await server.handle(request)
        }
        let store = InMemoryCredentialStore()
        let fixtureCredentials = await server.credentials
        try await store.setValue(storedCredentials ?? fixtureCredentials, for: .integration(.tapo, account: "default", kind: "cloud-credentials"))
        let instance = IntegrationInstance(id: "tapo-test", kind: .tapo, displayName: "Tapo Test")
        let endpoint = TapoDiscoveredDevice(
            host: "192.0.2.30",
            discoveryPort: 20002,
            deviceType: deviceType,
            deviceModel: "L530",
            deviceID: "fixture-device-id",
            encryptionType: .klap,
            loginVersion: 2,
            supportsHTTPS: false,
            httpPort: 80
        )
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client) {
            [endpoint]
        }
        return (adapter, client)
    }

    @Test func adapterDiscoversFixtureBulbAndRefreshesState() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server)

        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        #expect(devices.count == 1)
        let device = try #require(devices.first)
        #expect(device.name == "Fixture Bulb")
        #expect(device.supports(.power))
        #expect(device.supports(.brightness))
        #expect(device.supports(.colorHSV))
        #expect(device.supports(.colorTemperature))
        #expect(device.supports(.lightEffect))
        #expect(device.state[.brightnessPercent]?.intValue == 73)
        await adapter.stop()
    }

    @Test func startFallsBackToKnownDevicesWhenBroadcastDiscoveryFindsNone() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let client = ScriptedHTTPClient { request in
            try await server.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(credentials, for: .integration(.tapo, account: "default", kind: "cloud-credentials"))
        let instance = IntegrationInstance(id: "tapo-test", kind: .tapo, displayName: "Tapo Test")
        let endpoint = TapoDiscoveredDevice(
            host: "192.0.2.30",
            discoveryPort: 20002,
            deviceType: "SMART.TAPOBULB",
            deviceModel: "L530",
            deviceID: "fixture-device-id",
            encryptionType: .klap,
            loginVersion: 2,
            supportsHTTPS: false,
            httpPort: 80
        )
        let discovery = MutableTapoDiscovery(endpoints: [endpoint])
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client) {
            await discovery.discover()
        }

        try await adapter.start()
        await adapter.stop()
        await discovery.setEndpoints([])

        try await adapter.start()
        #expect(await adapter.isStarted)
        #expect(await adapter.healthSnapshot.state == .ready)
        let deviceID = DeviceID(integrationID: instance.id, nativeID: "fixture-device-id")
        _ = try await adapter.execute(.setPower(false), on: deviceID)
        #expect(await server.deviceOn == false)
        await adapter.stop()
    }

    @Test func rejectedTapoCredentialsPublishNeedsAuthenticationInsteadOfOfflineRetry() async throws {
        let serverCredentials = TapoCredentials(username: "fixture@example.com", password: "correct-password")
        let storedCredentials = TapoCredentials(username: "fixture@example.com", password: "wrong-password")
        let server = TapoKlapSmartFixtureDevice(credentials: serverCredentials)
        let (adapter, _) = try await makeAdapter(server: server, storedCredentials: storedCredentials)

        do {
            try await adapter.start()
            Issue.record("Tapo start unexpectedly succeeded with rejected credentials")
        } catch {}
        #expect(await adapter.healthSnapshot.state == .needsAuthentication)
        #expect(await adapter.isStarted == false)
    }

    @Test func unsupportedOnlyTapoDiscoveryPublishesUnsupportedInsteadOfOfflineRetry() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server, deviceType: "SMART.TAPOCAMERA")

        do {
            try await adapter.start()
            Issue.record("Tapo start unexpectedly succeeded with only unsupported devices")
        } catch {}
        #expect(await adapter.healthSnapshot.state == .unsupported)
        #expect(await adapter.isStarted == false)
    }

    @Test func adapterExecutesPowerBrightnessColorAndEffectCommands() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let device = try #require(try await adapter.discoverDevices().first)

        let powerResult = try await adapter.execute(.setPower(false), on: device.id)
        #expect(powerResult.status == .completed)
        #expect(powerResult.refreshPerformed)
        #expect(await server.deviceOn == false)

        _ = try await adapter.execute(.setBrightness(percent: 37), on: device.id)
        #expect(await server.brightness == 37)

        _ = try await adapter.execute(.setColorHSV(hue: 120, saturation: 80, brightness: 55), on: device.id)
        #expect(await server.hue == 120)
        #expect(await server.saturation == 80)
        #expect(await server.brightness == 55)
        #expect(await server.colorTemperature == 0)

        _ = try await adapter.execute(.setColorTemperature(kelvin: 4000, brightness: 60), on: device.id)
        #expect(await server.colorTemperature == 4000)
        #expect(await server.brightness == 60)

        _ = try await adapter.execute(.setLightEffect(effectID: "FX2"), on: device.id)
        #expect(await server.effectEnabled == true)
        #expect(await server.activeEffectID == "FX2")
        #expect(await server.effectBrightnesses["FX2"] == 60)
        #expect(await server.lastEditedEffectRule?["id"]?.stringValue == "FX2")

        _ = try await adapter.execute(.setBrightness(percent: 41), on: device.id)
        #expect(await server.effectBrightnesses["FX2"] == 41)
        #expect(await server.brightness == 60)
        let editedStates = try #require(await server.lastEditedEffectRule?["color_status_list"]?.arrayValue)
        #expect(editedStates.allSatisfy { $0.arrayValue?.first?.intValue == 41 })
        let effectDevice = try #require(try await adapter.discoverDevices().first)
        #expect(effectDevice.state[.brightnessPercent]?.intValue == 41)

        _ = try await adapter.execute(.clearLightEffect, on: device.id)
        #expect(await server.effectEnabled == false)

        let methods = await server.plaintextMethods
        #expect(methods.contains("set_device_info"))
        #expect(methods.contains("edit_dynamic_light_effect_rule"))
        #expect(methods.contains("set_dynamic_light_effect_rule_enable"))
        let editIndex = try #require(methods.firstIndex(of: "edit_dynamic_light_effect_rule"))
        let enableIndex = try #require(methods.firstIndex(of: "set_dynamic_light_effect_rule_enable"))
        #expect(editIndex < enableIndex)
        await adapter.stop()
    }

    @Test func refreshFailureMarksTapoOfflineAndRecoveryRestoresReadyHealth() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server)
        try await adapter.start()
        #expect(await adapter.healthSnapshot.state == .ready)

        await server.setNetworkFailureEnabled(true)
        do {
            try await adapter.refreshAll()
            Issue.record("Tapo refresh unexpectedly succeeded while the fixture network was unavailable")
        } catch TapoTransportError.transport {
        }
        let offlineHealth = await adapter.healthSnapshot
        #expect(offlineHealth.state == .offline)
        #expect(offlineHealth.retryAt != nil)

        await server.setNetworkFailureEnabled(false)
        try await adapter.refreshAll()
        #expect(await adapter.healthSnapshot.state == .ready)
        await adapter.stop()
    }

    @Test func authenticationFailureSuspendsTapoPolling() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server)
        try await adapter.start()
        #expect(await adapter.isPollingActive)

        await server.setNetworkFailureEnabled(true)
        do {
            try await adapter.refreshAll()
            Issue.record("Tapo refresh unexpectedly succeeded while the fixture network was unavailable")
        } catch TapoTransportError.transport {
        }
        await server.setNetworkFailureEnabled(false)
        await server.setCredentials(TapoCredentials(username: "fixture@example.com", password: "replacement-password"))

        await adapter.pollTick()
        #expect(await adapter.healthSnapshot.state == .needsAuthentication)
        #expect(await adapter.isPollingActive == false)
        await adapter.stop()
    }

    @Test func rediscoveryAuthenticationFailureDoesNotStopPollingWhileKnownDeviceRemainsReachable() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let client = ScriptedHTTPClient { request in
            try await server.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(credentials, for: .integration(.tapo, account: "default", kind: "cloud-credentials"))
        let instance = IntegrationInstance(id: "tapo-test", kind: .tapo, displayName: "Tapo Test")
        let knownEndpoint = TapoDiscoveredDevice(
            host: "192.0.2.30",
            discoveryPort: 20002,
            deviceType: "SMART.TAPOBULB",
            deviceModel: "L530",
            deviceID: "fixture-device-id",
            encryptionType: .klap,
            loginVersion: 2,
            supportsHTTPS: false,
            httpPort: 80
        )
        let rejectingEndpoint = TapoDiscoveredDevice(
            host: "192.0.2.31",
            discoveryPort: 20002,
            deviceType: "SMART.TAPOBULB",
            deviceModel: "L530",
            deviceID: "rejecting-device-id",
            encryptionType: .klap,
            loginVersion: 2,
            supportsHTTPS: false,
            httpPort: 80
        )
        let discovery = MutableTapoDiscovery(endpoints: [knownEndpoint])
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client) {
            await discovery.discover()
        }

        try await adapter.start()
        #expect(await adapter.isPollingActive)
        await discovery.setEndpoints([rejectingEndpoint])
        await server.setRejectedHosts(["192.0.2.31"])

        let devices = try await adapter.discoverDevices()
        #expect(devices.map(\.nativeID) == ["fixture-device-id"])
        #expect(await adapter.healthSnapshot.state == .ready)
        #expect(await adapter.isPollingActive)
        await adapter.stop()
    }

    @Test func signOutDuringKnownDeviceRecoveryDoesNotRestoreSession() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let recoveryGate = TapoRecoveryGate()
        let client = ScriptedHTTPClient { request in
            if request.url.path == "/app/handshake1" && request.url.host == "192.0.2.30" {
                await recoveryGate.waitIfEnabled()
            }
            return try await server.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(credentials, for: .integration(.tapo, account: "default", kind: "cloud-credentials"))
        let instance = IntegrationInstance(id: "tapo-test", kind: .tapo, displayName: "Tapo Test")
        let knownEndpoint = TapoDiscoveredDevice(
            host: "192.0.2.30",
            discoveryPort: 20002,
            deviceType: "SMART.TAPOBULB",
            deviceModel: "L530",
            deviceID: "fixture-device-id",
            encryptionType: .klap,
            loginVersion: 2,
            supportsHTTPS: false,
            httpPort: 80
        )
        let rejectingEndpoint = TapoDiscoveredDevice(
            host: "192.0.2.31",
            discoveryPort: 20002,
            deviceType: "SMART.TAPOBULB",
            deviceModel: "L530",
            deviceID: "rejecting-device-id",
            encryptionType: .klap,
            loginVersion: 2,
            supportsHTTPS: false,
            httpPort: 80
        )
        let discovery = MutableTapoDiscovery(endpoints: [knownEndpoint])
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client) {
            await discovery.discover()
        }

        try await adapter.start()
        await discovery.setEndpoints([rejectingEndpoint])
        await server.setRejectedHosts(["192.0.2.31"])
        await recoveryGate.enable()
        let rediscovery = Task {
            try await adapter.discoverDevices()
        }
        for _ in 0..<100 where !(await recoveryGate.started) {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        #expect(await recoveryGate.started)

        try await adapter.signOut()
        await recoveryGate.release()
        do {
            _ = try await rediscovery.value
            Issue.record("stale Tapo rediscovery unexpectedly restored a signed-out session")
        } catch is CancellationError {
        } catch {
            Issue.record("stale Tapo rediscovery failed with an unexpected error: \(error)")
        }

        let stored = try await store.value(for: .integration(.tapo, account: "default", kind: "cloud-credentials"), as: TapoCredentials.self)
        #expect(stored == nil)
        let deviceID = DeviceID(integrationID: instance.id, nativeID: "fixture-device-id")
        do {
            _ = try await adapter.execute(.setPower(false), on: deviceID)
            Issue.record("stale Tapo recovery left an executable device session behind")
        } catch HomeCoreError.deviceUnavailable {
        } catch {
            Issue.record("stale Tapo recovery probe failed with an unexpected error: \(error)")
        }
    }

    @Test func startCanRetryAfterCredentialsAreAddedLater() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let client = ScriptedHTTPClient { request in
            try await server.handle(request)
        }
        let store = InMemoryCredentialStore()
        let instance = IntegrationInstance(id: "tapo-test", kind: .tapo, displayName: "Tapo Test")
        let endpoint = TapoDiscoveredDevice(
            host: "192.0.2.30",
            discoveryPort: 20002,
            deviceType: "SMART.TAPOBULB",
            deviceModel: "L530",
            deviceID: "fixture-device-id",
            encryptionType: .klap,
            loginVersion: 2,
            supportsHTTPS: false,
            httpPort: 80
        )
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client) {
            [endpoint]
        }

        try await adapter.start()
        try await store.setValue(credentials, for: .integration(.tapo, account: "default", kind: "cloud-credentials"))
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        #expect(devices.count == 1)
        await adapter.stop()
    }

    @Test func signOutDuringAuthenticationPreventsCredentialPersistence() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let client = ScriptedHTTPClient { request in
            try await server.handle(request)
        }
        let store = InMemoryCredentialStore()
        let instance = IntegrationInstance(id: "tapo-test", kind: .tapo, displayName: "Tapo Test")
        let endpoint = TapoDiscoveredDevice(
            host: "192.0.2.30",
            discoveryPort: 20002,
            deviceType: "SMART.TAPOBULB",
            deviceModel: "L530",
            deviceID: "fixture-device-id",
            encryptionType: .klap,
            loginVersion: 2,
            supportsHTTPS: false,
            httpPort: 80
        )
        let gate = BlockingDiscoveryGate()
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client) {
            await gate.wait()
            return [endpoint]
        }

        let authentication = Task {
            try await adapter.beginAuthentication(.usernamePassword(username: credentials.username, password: credentials.password))
        }
        for _ in 0..<100 where !(await gate.started) {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        #expect(await gate.started)

        try await adapter.signOut()
        await gate.release()
        let continuation = try await authentication.value
        if case .authenticated = continuation {
            Issue.record("stale Tapo authentication unexpectedly completed as authenticated")
        }
        let stored = try await store.value(for: .integration(.tapo, account: "default", kind: "cloud-credentials"), as: TapoCredentials.self)
        #expect(stored == nil)
        let deviceID = DeviceID(integrationID: instance.id, nativeID: "fixture-device-id")
        do {
            _ = try await adapter.execute(.setPower(false), on: deviceID)
            Issue.record("stale Tapo authentication left an executable device session behind")
        } catch HomeCoreError.deviceUnavailable {
        } catch {
            Issue.record("stale Tapo authentication probe failed with an unexpected error: \(error)")
        }
        await adapter.stop()
    }

}
