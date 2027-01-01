import Foundation
import Testing
@testable import HomeCore

actor TapoKlapSmartFixtureDevice {
    enum Personality: Sendable {
        case bulb
        case hub
        case powerStrip
    }

    private(set) var credentials: TapoCredentials
    let personality: Personality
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
    private(set) var setDeviceInfoParams: [JSONValue] = []
    private(set) var controlChildRequests: [JSONValue] = []
    private(set) var wallSwitchChildOn = true
    private(set) var stripChildOn: [String: Bool] = ["strip-child-1": true, "strip-child-2": false]
    private(set) var trvTargetTemperature = 21.0
    private(set) var trvFrostProtectionOn = false
    private(set) var scheduleEnabled = true
    private(set) var scheduleRules: [JSONValue] = [
        .object([
            "id": .string("S0"),
            "enable": .bool(true),
            "year": .number(1970),
            "month": .number(1),
            "day": .number(1),
            "time_offset": .number(0),
            "week_day": .number(127),
            "s_min": .number(420),
            "e_min": .number(0),
            "s_type": .string("normal"),
            "e_type": .string("normal"),
            "e_action": .string("none"),
            "mode": .string("repeat"),
            "desired_states": .object(["on": .bool(true)])
        ])
    ]
    private(set) var countdownRules: [JSONValue] = []
    private(set) var awayModeEnabled = false
    private(set) var awayModeRules: [JSONValue] = []
    private(set) var automationRequests: [JSONValue] = []
    private var childStatuses: [String: String] = [:]
    private var childComponentListMalformed = false
    private var networkFailureEnabled = false
    private var rejectedHosts: Set<String> = []
    /// Simulates a lost response after the device already applied the add:
    /// the rule is stored but the reply carries no rule id.
    private var loseNextAddScheduleRuleResponse = false

    func setLoseNextAddScheduleRuleResponse() {
        loseNextAddScheduleRuleResponse = true
    }

    /// Simulates an add whose reply carried no id and that never reached the
    /// device's rule list, so reconciliation cannot adopt anything.
    private var rejectNextAddScheduleRuleWithoutStoring = false

    func setRejectAddScheduleRuleWithoutStoring() {
        rejectNextAddScheduleRuleWithoutStoring = true
    }

    init(credentials: TapoCredentials, personality: Personality = .bulb) {
        self.credentials = credentials
        self.personality = personality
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

    func setChildStatus(_ childID: String, status: String) {
        childStatuses[childID] = status
    }

    func setChildComponentListMalformed(_ malformed: Bool) {
        childComponentListMalformed = malformed
    }

    private func childStatus(_ childID: String) -> String {
        childStatuses[childID] ?? "online"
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
            return componentNegotiation()
        case "get_device_info":
            return parentDeviceInfo()
        case "get_child_device_list":
            return childDeviceList()
        case "get_child_device_component_list":
            return childComponentListMalformed ? .object([:]) : childComponentList()
        case "control_child":
            return performControlChild(params)
        case "get_dynamic_light_effect_rules":
            return effectRulesResponse()
        case "set_device_info":
            setDeviceInfoParams.append(params ?? .null)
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
        case "get_schedule_rules":
            return scheduleRulesResponse()
        case "add_schedule_rule":
            guard let params else { return nil }
            if rejectNextAddScheduleRuleWithoutStoring {
                rejectNextAddScheduleRuleWithoutStoring = false
                recordAutomationRequest(method: method, params: params)
                return nil
            }
            var ruleObject = params.objectValue ?? [:]
            let id = "S\(scheduleRules.count + 1)"
            ruleObject["id"] = .string(id)
            scheduleRules.append(.object(ruleObject))
            recordAutomationRequest(method: method, params: params)
            if loseNextAddScheduleRuleResponse {
                loseNextAddScheduleRuleResponse = false
                // The device applied the rule, but the reply was lost: no id
                // is returned, so the client cannot know whether it landed.
                return nil
            }
            return .object(["id": .string(id)])
        case "edit_schedule_rule":
            guard let params, let id = params["id"]?.stringValue else { return nil }
            if let index = scheduleRules.firstIndex(where: { $0["id"]?.stringValue == id }) {
                scheduleRules[index] = params
            }
            recordAutomationRequest(method: method, params: params)
            return nil
        case "remove_schedule_rules":
            if params?["remove_all"]?.boolValue == true {
                scheduleRules.removeAll()
            } else {
                let ids = Set(params?["rule_list"]?.arrayValue?.compactMap { $0["id"]?.stringValue } ?? [])
                scheduleRules.removeAll { ids.contains($0["id"]?.stringValue ?? "") }
            }
            recordAutomationRequest(method: method, params: params ?? .null)
            return nil
        case "set_schedule_all_enable":
            scheduleEnabled = params?["enable"]?.boolValue ?? false
            recordAutomationRequest(method: method, params: params ?? .null)
            return nil
        case "get_countdown_rules":
            return countdownRulesResponse()
        case "add_countdown_rule":
            guard let params else { return nil }
            var ruleObject = params.objectValue ?? [:]
            let id = "C\(countdownRules.count + 1)"
            ruleObject["id"] = .string(id)
            ruleObject["remain"] = params["delay"] ?? .number(0)
            countdownRules.append(.object(ruleObject))
            recordAutomationRequest(method: method, params: params)
            return .object(["id": .string(id)])
        case "edit_countdown_rule":
            guard let params, let id = params["id"]?.stringValue else { return nil }
            if let index = countdownRules.firstIndex(where: { $0["id"]?.stringValue == id }) {
                countdownRules[index] = params
            }
            recordAutomationRequest(method: method, params: params)
            return nil
        case "remove_countdown_rules":
            if params?["remove_all"]?.boolValue == true {
                countdownRules.removeAll()
            } else {
                let ids = Set(params?["rule_list"]?.arrayValue?.compactMap { $0["id"]?.stringValue } ?? [])
                countdownRules.removeAll { ids.contains($0["id"]?.stringValue ?? "") }
            }
            recordAutomationRequest(method: method, params: params ?? .null)
            return nil
        case "get_antitheft_rules":
            return awayModeRulesResponse()
        case "add_antitheft_rule":
            guard let params else { return nil }
            var ruleObject = params.objectValue ?? [:]
            let id = "A\(awayModeRules.count + 1)"
            ruleObject["id"] = .string(id)
            awayModeRules.append(.object(ruleObject))
            recordAutomationRequest(method: method, params: params)
            return .object(["id": .string(id)])
        case "edit_antitheft_rule":
            guard let params, let id = params["id"]?.stringValue else { return nil }
            if let index = awayModeRules.firstIndex(where: { $0["id"]?.stringValue == id }) {
                awayModeRules[index] = params
            }
            recordAutomationRequest(method: method, params: params)
            return nil
        case "remove_antitheft_rules":
            if params?["remove_all"]?.boolValue == true {
                awayModeRules.removeAll()
            } else {
                let ids = Set(params?["rule_list"]?.arrayValue?.compactMap { $0["id"]?.stringValue } ?? [])
                awayModeRules.removeAll { ids.contains($0["id"]?.stringValue ?? "") }
            }
            recordAutomationRequest(method: method, params: params ?? .null)
            return nil
        case "set_antitheft_all_enable":
            awayModeEnabled = params?["enable"]?.boolValue ?? false
            recordAutomationRequest(method: method, params: params ?? .null)
            return nil
        default:
            return .object([:])
        }
    }

    private func componentNegotiation() -> JSONValue {
        let ids: [String]
        switch personality {
        case .bulb:
            ids = ["device", "brightness", "color", "color_temperature", "light_effect", "schedule", "countdown", "antitheft"]
        case .hub, .powerStrip:
            ids = ["device", "child_device"]
        }
        return .object(["component_list": .array(ids.map(component))])
    }

    private func parentDeviceInfo() -> JSONValue {
        switch personality {
        case .bulb:
            return bulbDeviceInfo()
        case .hub:
            return .object([
                "device_id": .string("fixture-hub-id"),
                "type": .string("SMART.TAPOHUB"),
                "model": .string("H100"),
                "nickname": .string("Rml4dHVyZSBIdWI="),
                "fw_ver": .string("fixture-hub-fw"),
                "hw_ver": .string("fixture-hub-hw"),
                "rssi": .number(-57)
            ])
        case .powerStrip:
            return .object([
                "device_id": .string("fixture-strip-id"),
                "type": .string("SMART.TAPOPLUG"),
                "model": .string("P300"),
                "nickname": .string("Rml4dHVyZSBTdHJpcA=="),
                "fw_ver": .string("fixture-strip-fw"),
                "hw_ver": .string("fixture-strip-hw"),
                "rssi": .number(-52)
            ])
        }
    }

    private func childDeviceList() -> JSONValue {
        let children: [JSONValue]
        switch personality {
        case .bulb:
            children = []
        case .hub:
            children = [trvChildInfo(), temperatureChildInfo(), motionChildInfo(), contactChildInfo(), wallSwitchChildInfo()]
        case .powerStrip:
            children = [stripChildInfo(id: "strip-child-1", position: 1), stripChildInfo(id: "strip-child-2", position: 2)]
        }
        return .object([
            "child_device_list": .array(children),
            "start_index": .number(0),
            "sum": .number(Double(children.count))
        ])
    }

    private func childComponentList() -> JSONValue {
        func entry(_ id: String, _ components: [String]) -> JSONValue {
            .object([
                "device_id": .string(id),
                "component_list": .array(components.map(component))
            ])
        }
        let entries: [JSONValue]
        switch personality {
        case .bulb:
            entries = []
        case .hub:
            entries = [
                entry("trv-child-id", ["device", "temp_control", "temperature", "battery_detect"]),
                entry("temp-child-id", ["device", "temperature", "humidity", "battery_detect"]),
                entry("motion-child-id", ["device", "battery_detect"]),
                entry("contact-child-id", ["device", "battery_detect"]),
                entry("switch-child-id", ["device", "battery_detect"])
            ]
        case .powerStrip:
            entries = [
                entry("strip-child-1", ["device"]),
                entry("strip-child-2", ["device"])
            ]
        }
        return .object(["child_component_list": .array(entries)])
    }

    private func trvChildInfo() -> JSONValue {
        .object([
            "device_id": .string("trv-child-id"),
            "type": .string("SMART.KASAENERGY"),
            "model": .string("KE100"),
            "category": .string("subg.trv"),
            "status": .string(childStatus("trv-child-id")),
            "nickname": .string("QmVkcm9vbSBUUlY="),
            "current_temp": .number(20),
            "target_temp": .number(trvTargetTemperature),
            "min_control_temp": .number(5),
            "max_control_temp": .number(30),
            "temp_unit": .string("celsius"),
            "frost_protection_on": .bool(trvFrostProtectionOn),
            "trv_states": .array(trvFrostProtectionOn ? [] : [.string("heating")]),
            "battery_percentage": .number(87),
            "at_low_battery": .bool(false),
            "rssi": .number(-43)
        ])
    }

    private func temperatureChildInfo() -> JSONValue {
        .object([
            "device_id": .string("temp-child-id"),
            "type": .string("SMART.TAPOSENSOR"),
            "model": .string("T315"),
            "category": .string("subg.trigger.temp-hmdt-sensor"),
            "status": .string(childStatus("temp-child-id")),
            "nickname": .string("Um9vbSBTZW5zb3I="),
            "current_temp": .number(22.5),
            "current_humidity": .number(45),
            "temp_unit": .string("celsius"),
            "battery_percentage": .number(76),
            "at_low_battery": .bool(false)
        ])
    }

    private func motionChildInfo() -> JSONValue {
        .object([
            "device_id": .string("motion-child-id"),
            "type": .string("SMART.TAPOSENSOR"),
            "model": .string("T100"),
            "category": .string("subg.trigger.motion-sensor"),
            "status": .string(childStatus("motion-child-id")),
            "nickname": .string("TW90aW9uIFNlbnNvcg=="),
            "detected": .bool(true),
            "at_low_battery": .bool(false)
        ])
    }

    private func contactChildInfo() -> JSONValue {
        .object([
            "device_id": .string("contact-child-id"),
            "type": .string("SMART.TAPOSENSOR"),
            "model": .string("T110"),
            "category": .string("subg.trigger.contact-sensor"),
            "status": .string(childStatus("contact-child-id")),
            "nickname": .string("RG9vciBTZW5zb3I="),
            "open": .bool(false),
            "at_low_battery": .bool(true)
        ])
    }

    private func wallSwitchChildInfo() -> JSONValue {
        .object([
            "device_id": .string("switch-child-id"),
            "type": .string("SMART.TAPOSWITCH"),
            "model": .string("S210"),
            "category": .string("subg.plugswitch.switch"),
            "status": .string(childStatus("switch-child-id")),
            "nickname": .string("V2FsbCBTd2l0Y2g="),
            "device_on": .bool(wallSwitchChildOn),
            "battery_percentage": .number(91),
            "is_low": .bool(false)
        ])
    }

    private func stripChildInfo(id: String, position: Int) -> JSONValue {
        .object([
            "device_id": .string(id),
            "type": .string("SMART.TAPOPLUG"),
            "model": .string("P300"),
            "category": .string("plug.powerstrip.sub-plug"),
            "nickname": .string(position == 1 ? "T3V0bGV0IE9uZQ==" : "T3V0bGV0IFR3bw=="),
            "device_on": .bool(stripChildOn[id] ?? false),
            "position": .number(Double(position)),
            "slot_number": .number(3)
        ])
    }

    private func performControlChild(_ params: JSONValue?) -> JSONValue? {
        guard let params,
              let childID = params["device_id"]?.stringValue,
              let requestData = params["requestData"],
              let method = requestData["method"]?.stringValue else {
            return .object(["responseData": .object(["error_code": .number(-1003)])])
        }
        controlChildRequests.append(params)
        var responseData: [String: JSONValue] = ["error_code": .number(0)]
        switch method {
        case "set_device_info":
            applyChildDeviceInfo(childID: childID, params: requestData["params"])
        case "get_device_info":
            responseData["result"] = childInfo(id: childID)
        default:
            responseData["error_code"] = .number(-1003)
        }
        return .object(["responseData": .object(responseData)])
    }

    private func childInfo(id: String) -> JSONValue? {
        switch id {
        case "trv-child-id": return trvChildInfo()
        case "temp-child-id": return temperatureChildInfo()
        case "motion-child-id": return motionChildInfo()
        case "contact-child-id": return contactChildInfo()
        case "switch-child-id": return wallSwitchChildInfo()
        case "strip-child-1": return stripChildInfo(id: id, position: 1)
        case "strip-child-2": return stripChildInfo(id: id, position: 2)
        default: return nil
        }
    }

    private func applyChildDeviceInfo(childID: String, params: JSONValue?) {
        if childID == "switch-child-id", let on = params?["device_on"]?.boolValue {
            wallSwitchChildOn = on
        }
        if childID.hasPrefix("strip-child-"), let on = params?["device_on"]?.boolValue {
            stripChildOn[childID] = on
        }
        if childID == "trv-child-id" {
            if let target = params?["target_temp"]?.doubleValue {
                trvTargetTemperature = target
            }
            if let frostProtection = params?["frost_protection_on"]?.boolValue {
                trvFrostProtectionOn = frostProtection
            }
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

    private func scheduleRulesResponse() -> JSONValue {
        .object([
            "enable": .bool(scheduleEnabled),
            "rule_list": .array(scheduleRules),
            "schedule_rule_max_count": .number(32),
            "start_index": .number(0),
            "sum": .number(Double(scheduleRules.count))
        ])
    }

    private func countdownRulesResponse() -> JSONValue {
        .object([
            "enable": .bool(!countdownRules.isEmpty),
            "rule_list": .array(countdownRules),
            "countdown_rule_max_count": .number(1)
        ])
    }

    private func awayModeRulesResponse() -> JSONValue {
        .object([
            "enable": .bool(awayModeEnabled),
            "rule_list": .array(awayModeRules),
            "antitheft_rule_max_count": .number(1)
        ])
    }

    private func recordAutomationRequest(method: String, params: JSONValue) {
        automationRequests.append(.object([
            "method": .string(method),
            "params": params
        ]))
    }

    private func component(_ id: String) -> JSONValue {
        .object(["id": .string(id), "ver_code": .number(1)])
    }

    private func bulbDeviceInfo() -> JSONValue {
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
    private(set) var probeHosts: [String] = []
    private(set) var broadcastCount = 0

    init(endpoints: [TapoDiscoveredDevice]) {
        self.endpoints = endpoints
    }

    func setEndpoints(_ endpoints: [TapoDiscoveredDevice]) {
        self.endpoints = endpoints
    }

    func discover() -> [TapoDiscoveredDevice] {
        broadcastCount += 1
        return endpoints
    }

    func probe(_ host: String) -> [TapoDiscoveredDevice] {
        probeHosts.append(host)
        return endpoints.filter { $0.host == host }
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
    private func makeAdapter(server: TapoKlapSmartFixtureDevice, storedCredentials: TapoCredentials? = nil, seedsCredentialStore: Bool = true, deviceType: String = "SMART.TAPOBULB", deviceModel: String = "L530", deviceID: String = "fixture-device-id") async throws -> (TapoAdapter, ScriptedHTTPClient) {
        let client = ScriptedHTTPClient { request in
            try await server.handle(request)
        }
        let store = InMemoryCredentialStore()
        let fixtureCredentials = await server.credentials
        if seedsCredentialStore {
            try await store.setValue(storedCredentials ?? fixtureCredentials, for: .integration(.tapo, account: "default", kind: "cloud-credentials"))
        }
        let instance = IntegrationInstance(id: "tapo-test", kind: .tapo, displayName: "Tapo Test")
        let endpoint = TapoDiscoveredDevice(
            host: "192.0.2.30",
            discoveryPort: 20002,
            deviceType: deviceType,
            deviceModel: deviceModel,
            deviceID: deviceID,
            encryptionType: .klap,
            loginVersion: 2,
            supportsHTTPS: false,
            httpPort: 80
        )
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client, discoveryProvider: {
            [endpoint]
        })
        return (adapter, client)
    }

    @Test func manualRefreshDiscoversAndMergesWithKnownInventory() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "fixture-password")
        let bulb = TapoKlapSmartFixtureDevice(credentials: credentials)
        let strip = TapoKlapSmartFixtureDevice(credentials: credentials, personality: .powerStrip)
        let client = ScriptedHTTPClient { request in
            if request.url.host == "192.0.2.30" { return try await bulb.handle(request) }
            return try await strip.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(credentials, for: .integration(.tapo, account: "default", kind: "cloud-credentials"))
        let first = TapoDiscoveredDevice(host: "192.0.2.30", discoveryPort: 20002, deviceType: "SMART.TAPOBULB",
                                        deviceModel: "L530", deviceID: "fixture-device-id", encryptionType: .klap, loginVersion: 2)
        let second = TapoDiscoveredDevice(host: "192.0.2.31", discoveryPort: 20002, deviceType: "SMART.TAPOPLUG",
                                         deviceModel: "P300", deviceID: "fixture-strip-id", encryptionType: .klap, loginVersion: 2)
        let discovery = MutableTapoDiscovery(endpoints: [first])
        let instance = IntegrationInstance(id: "tapo-merge", kind: .tapo, displayName: "Fixture",
                                           config: ["manualHosts": "192.168.1.33"])
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client,
                                  savedHosts: ["192.0.2.32"], unicastDiscovery: { await discovery.probe($0) },
                                  discoveryProvider: { await discovery.discover() })
        try await adapter.start()
        #expect(Set(await discovery.probeHosts) == ["192.0.2.32", "192.168.1.33"])
        await adapter.pollTick()
        #expect(await discovery.broadcastCount == 1)
        await discovery.setEndpoints([second])
        try await adapter.refreshAll()
        #expect(await discovery.broadcastCount == 2)
        #expect(Set(await discovery.probeHosts).contains(first.host))
        let stream = adapter.eventStream()
        var iterator = stream.makeAsyncIterator()
        let event = await iterator.next()
        guard case .devicesChanged(let devices) = event else {
            Issue.record("Expected replay of merged inventory")
            await adapter.stop()
            return
        }
        #expect(devices.contains { $0.nativeID == "fixture-device-id" })
        #expect(devices.contains { $0.nativeID == "fixture-strip-id" })
        #expect(devices.first { $0.nativeID == "fixture-device-id" }?.metadata["host"] == first.host)
        await adapter.stop()
    }

    @Test func persistedAddressesAreProbedAfterAdapterRestoration() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "fixture-password")
        let store = InMemoryCredentialStore()
        try await store.setValue(credentials, for: .integration(.tapo, account: "default", kind: "cloud-credentials"))
        let persistence = try PersistenceController()
        let instance = IntegrationInstance(id: "tapo-restore", kind: .tapo, displayName: "Fixture")
        try await persistence.saveIntegration(instance)
        let controller = HomeController(persistence: persistence, credentialStore: store)
        try await controller.start()
        let endpoint = TapoDiscoveredDevice(host: "192.0.2.30", discoveryPort: 20002, deviceType: "SMART.TAPOBULB",
                                            deviceID: "fixture-device-id", encryptionType: .klap, loginVersion: 2)
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let client = ScriptedHTTPClient { try await server.handle($0) }
        let discovery = MutableTapoDiscovery(endpoints: [endpoint])
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client,
                                  unicastDiscovery: { await discovery.probe($0) }, discoveryProvider: { await discovery.discover() })
        await controller.registerAdapter(adapter)
        try await adapter.start()
        try await controller.addTapoManualHost(id: instance.id, host: "192.168.1.31")
        for _ in 0..<100 {
            let persisted = try await persistence.integrations().first
            if persisted?.config["tapoDiscoveryHosts"]?.contains(endpoint.host) == true,
               try await persistence.devices().first?.metadata["host"] == endpoint.host { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let persisted = try #require(try await persistence.integrations().first)
        #expect(persisted.config["manualHosts"] == "192.168.1.31")
        #expect(persisted.config["tapoDiscoveryHosts"]?.contains(endpoint.host) == true)
        #expect(try await persistence.devices().first?.metadata["host"] == endpoint.host)
        await controller.stop()

        let restored = TapoAdapter(instance: persisted, credentialStore: store, httpClient: client,
                                   unicastDiscovery: { await discovery.probe($0) }, discoveryProvider: { [] })
        try await restored.start()
        #expect(Set(await discovery.probeHosts).isSuperset(of: [endpoint.host, "192.168.1.31"]))
        #expect(await restored.healthSnapshot.state == .degraded)
        await restored.stop()
    }

    @Test func partialSignInReportsRejectedDeviceAndKeepsHealthyOne() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "fixture-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        await server.setRejectedHosts(["192.0.2.31"])
        let store = InMemoryCredentialStore()
        let client = ScriptedHTTPClient { try await server.handle($0) }
        let first = TapoDiscoveredDevice(host: "192.0.2.30", discoveryPort: 20002, deviceType: "SMART.TAPOBULB",
                                        deviceID: "fixture-device-id", encryptionType: .klap, loginVersion: 2)
        var rejected = first
        rejected.host = "192.0.2.31"
        rejected.deviceID = "rejected-fixture"
        let endpoints = [first, rejected]
        let adapter = TapoAdapter(instance: IntegrationInstance(id: "partial", kind: .tapo, displayName: "Fixture"),
                                  credentialStore: store, httpClient: client, discoveryProvider: { endpoints })
        let result = try await adapter.beginAuthentication(.usernamePassword(username: credentials.username, password: credentials.password))
        if case .authenticated = result {} else { Issue.record("Healthy device should allow sign-in") }
        #expect(await adapter.healthSnapshot.state == .degraded)
        #expect(await adapter.healthSnapshot.tapoDiscoveryIssues == ["192.0.2.31: authentication failed"])
        try await adapter.start()
        await adapter.pollTick()
        #expect(await adapter.healthSnapshot.tapoDiscoveryIssues == ["192.0.2.31: authentication failed"])
        await adapter.stop()
    }

    @Test func rediscoveryCooldownAndManualIPv4Validation() {
        let now = Date(timeIntervalSince1970: 1000)
        #expect(TapoAdapter.shouldRediscover(lastDiscoveryAt: nil, now: now))
        #expect(!TapoAdapter.shouldRediscover(lastDiscoveryAt: now.addingTimeInterval(-59), now: now))
        #expect(TapoAdapter.shouldRediscover(lastDiscoveryAt: now.addingTimeInterval(-60), now: now))
        #expect(TapoAdapter.isValidIPv4("192.168.1.23"))
        #expect(!TapoAdapter.isValidIPv4("192.168.1.256"))
        #expect(!TapoAdapter.isValidIPv4("https://192.168.1.23"))
        // Manual addresses are LAN-only: RFC1918, loopback and link-local pass.
        #expect(TapoAdapter.isValidManualIPv4("10.0.0.5"))
        #expect(TapoAdapter.isValidManualIPv4("172.16.0.9"))
        #expect(TapoAdapter.isValidManualIPv4("172.31.255.1"))
        #expect(TapoAdapter.isValidManualIPv4("192.168.1.33"))
        #expect(TapoAdapter.isValidManualIPv4("127.0.0.1"))
        #expect(TapoAdapter.isValidManualIPv4("169.254.10.20"))
        // Public or non-private addresses are rejected before any probe.
        #expect(!TapoAdapter.isValidManualIPv4("172.15.0.1"))
        #expect(!TapoAdapter.isValidManualIPv4("172.32.0.1"))
        #expect(!TapoAdapter.isValidManualIPv4("8.8.8.8"))
        #expect(!TapoAdapter.isValidManualIPv4("192.169.1.1"))
        #expect(!TapoAdapter.isValidManualIPv4("169.253.1.1"))
        #expect(!TapoAdapter.isValidManualIPv4("fe80::1"))
        #expect(!TapoAdapter.isValidManualIPv4("tapo.local"))
        #expect(TapoAdapter.parseHosts("192.168.1.5, 8.8.8.8; 10.0.0.2\nnot-an-ip") == ["192.168.1.5", "10.0.0.2"])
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

    @Test func adapterDiscoversHubChildrenAndControlsThemThroughControlChild() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials, personality: .hub)
        let (adapter, _) = try await makeAdapter(server: server, deviceType: "SMART.TAPOHUB", deviceModel: "H100", deviceID: "fixture-hub-id")

        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        #expect(devices.count == 6)
        let parent = try #require(devices.first { $0.nativeID == "fixture-hub-id" })
        #expect(parent.supports(.connectivity))
        #expect(!parent.supports(.power))

        let trv = try #require(devices.first { $0.nativeID == "trv-child-id" })
        #expect(trv.supports(.thermostat))
        #expect(trv.state[.targetTemperatureCelsius]?.doubleValue == 21)
        #expect(trv.metadata["tapo.parentDeviceID"] == "fixture-hub-id")
        let temperatureSensor = try #require(devices.first { $0.nativeID == "temp-child-id" })
        #expect(temperatureSensor.supports(.temperatureSensor))
        #expect(temperatureSensor.supports(.humiditySensor))
        #expect(temperatureSensor.state[.temperatureCelsius]?.doubleValue == 22.5)
        #expect(temperatureSensor.state[.humidityPercent]?.doubleValue == 45)
        let motionSensor = try #require(devices.first { $0.nativeID == "motion-child-id" })
        #expect(motionSensor.supports(.motionSensor))
        #expect(motionSensor.state[.motionDetected]?.boolValue == true)
        let contactSensor = try #require(devices.first { $0.nativeID == "contact-child-id" })
        #expect(contactSensor.supports(.contactSensor))
        #expect(contactSensor.state[.contactOpen]?.boolValue == false)
        let wallSwitch = try #require(devices.first { $0.nativeID == "switch-child-id" })
        #expect(wallSwitch.supports(.power))
        #expect(wallSwitch.state[.power]?.boolValue == true)

        let powerResult = try await adapter.execute(.setPower(false), on: wallSwitch.id)
        #expect(powerResult.status == .completed)
        #expect(powerResult.refreshPerformed)
        #expect(await server.wallSwitchChildOn == false)
        var controlRequests = await server.controlChildRequests
        var lastRequest = try #require(controlRequests.last)
        #expect(lastRequest["device_id"]?.stringValue == "switch-child-id")
        #expect(lastRequest["requestData"]?["method"]?.stringValue == "set_device_info")
        #expect(lastRequest["requestData"]?["params"]?["device_on"]?.boolValue == false)

        _ = try await adapter.execute(.setThermostatSetpoint(celsius: 22.5), on: trv.id)
        #expect(await server.trvTargetTemperature == 22.5)
        #expect(await server.trvFrostProtectionOn == false)
        controlRequests = await server.controlChildRequests
        lastRequest = try #require(controlRequests.last)
        #expect(lastRequest["device_id"]?.stringValue == "trv-child-id")
        #expect(lastRequest["requestData"]?["params"]?["target_temp"]?.doubleValue == 22.5)
        #expect(lastRequest["requestData"]?["params"]?["frost_protection_on"]?.boolValue == false)

        _ = try await adapter.execute(.setThermostatMode(.heat), on: trv.id)
        #expect(await server.trvFrostProtectionOn == false)
        controlRequests = await server.controlChildRequests
        lastRequest = try #require(controlRequests.last)
        #expect(lastRequest["device_id"]?.stringValue == "trv-child-id")
        #expect(lastRequest["requestData"]?["params"]?["frost_protection_on"]?.boolValue == false)

        _ = try await adapter.execute(.setThermostatMode(.off), on: trv.id)
        #expect(await server.trvFrostProtectionOn == true)
        controlRequests = await server.controlChildRequests
        lastRequest = try #require(controlRequests.last)
        #expect(lastRequest["device_id"]?.stringValue == "trv-child-id")
        #expect(lastRequest["requestData"]?["params"]?["frost_protection_on"]?.boolValue == true)

        let refreshedDevices = try await adapter.discoverDevices()
        let refreshedTRV = try #require(refreshedDevices.first { $0.nativeID == "trv-child-id" })
        #expect(refreshedTRV.state[.targetTemperatureCelsius]?.doubleValue == 22.5)
        #expect(refreshedTRV.state[.thermostatMode]?.stringValue == "off")
        #expect(refreshedTRV.state[.heatingAction]?.stringValue == "off")
        await adapter.stop()
    }

    @Test func offlineHubChildRejectsWritesBeforeControlChildRequest() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials, personality: .hub)
        let (adapter, _) = try await makeAdapter(server: server, deviceType: "SMART.TAPOHUB", deviceModel: "H100", deviceID: "fixture-hub-id")
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let wallSwitch = try #require(devices.first { $0.nativeID == "switch-child-id" })

        await server.setChildStatus("switch-child-id", status: "offline")
        try await adapter.refreshAll()
        let writeCount = await server.controlChildRequests.count
        do {
            _ = try await adapter.execute(.setPower(false), on: wallSwitch.id)
            Issue.record("offline Tapo child unexpectedly accepted a write")
        } catch HomeCoreError.deviceUnavailable {
        } catch {
            Issue.record("offline Tapo child write failed with an unexpected error: \(error)")
        }
        #expect(await server.controlChildRequests.count == writeCount)
        await adapter.stop()
    }

    @Test func powerStripChildrenAreIndividuallyControllableThroughControlChild() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials, personality: .powerStrip)
        let (adapter, _) = try await makeAdapter(server: server, deviceType: "SMART.TAPOPLUG", deviceModel: "P300", deviceID: "fixture-strip-id")

        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        #expect(devices.count == 3)
        let parent = try #require(devices.first { $0.nativeID == "fixture-strip-id" })
        #expect(!parent.supports(.power))
        let outletOne = try #require(devices.first { $0.nativeID == "strip-child-1" })
        let outletTwo = try #require(devices.first { $0.nativeID == "strip-child-2" })
        #expect(outletOne.name == "Outlet One")
        #expect(outletOne.state[.power]?.boolValue == true)
        #expect(outletTwo.name == "Outlet Two")
        #expect(outletTwo.state[.power]?.boolValue == false)
        #expect(outletTwo.metadata["tapo.parentDeviceID"] == "fixture-strip-id")

        let result = try await adapter.execute(.setPower(true), on: outletTwo.id)
        #expect(result.status == .completed)
        #expect(result.refreshPerformed)
        #expect(await server.stripChildOn["strip-child-2"] == true)
        let lastRequest = try #require(await server.controlChildRequests.last)
        #expect(lastRequest["device_id"]?.stringValue == "strip-child-2")
        #expect(lastRequest["requestData"]?["method"]?.stringValue == "set_device_info")
        #expect(lastRequest["requestData"]?["params"]?["device_on"]?.boolValue == true)
        await adapter.stop()
    }


    @Test func malformedPowerStripComponentListRecoversChildrenOnRefresh() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials, personality: .powerStrip)
        let (adapter, _) = try await makeAdapter(server: server, deviceType: "SMART.TAPOPLUG", deviceModel: "P300", deviceID: "fixture-strip-id")
        await server.setChildComponentListMalformed(true)

        try await adapter.start()
        let initialDevices = try await adapter.discoverDevices()
        #expect(initialDevices.count == 1)
        #expect(initialDevices.first?.nativeID == "fixture-strip-id")

        await server.setChildComponentListMalformed(false)
        try await adapter.refreshAll()
        let outletID = DeviceID(integrationID: "tapo-test", nativeID: "strip-child-2")
        _ = try await adapter.execute(.setPower(true), on: outletID)
        #expect(await server.stripChildOn["strip-child-2"] == true)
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
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client, discoveryProvider: {
            await discovery.discover()
        })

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

    @Test func failedFirstTapoLoginPublishesNeedsAuthentication() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server, seedsCredentialStore: false)

        let continuation = try await adapter.beginAuthentication(.usernamePassword(username: credentials.username, password: "wrong-password"))

        guard case .failed = continuation else {
            Issue.record("Tapo first login unexpectedly did not fail")
            return
        }
        #expect(await adapter.healthSnapshot.state == .needsAuthentication)
    }

    @Test func failedReplacementTapoLoginPublishesDegradedWithPriorCredentials() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server)
        try await adapter.start()
        #expect(await adapter.healthSnapshot.state == .ready)

        let continuation = try await adapter.beginAuthentication(.usernamePassword(username: credentials.username, password: "wrong-replacement-password"))

        guard case .failed = continuation else {
            Issue.record("Tapo replacement login unexpectedly did not fail")
            return
        }
        #expect(await adapter.healthSnapshot.state == .degraded)
        #expect(await adapter.isPollingActive)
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

    @Test func unsupportedTapoDeviceTypeIsListedWithoutCapabilitiesOrLogin() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, client) = try await makeAdapter(server: server, deviceType: "SMART.TAPOCAMERA", deviceModel: "C200")

        try await adapter.start()
        let device = try #require(try await adapter.discoverDevices().first)
        #expect(device.name == "C200")
        #expect(device.capabilities.isEmpty)
        #expect(device.metadata[Device.unsupportedReasonKey] == "HOMEos does not support SMART.TAPOCAMERA devices yet.")
        #expect(await adapter.healthSnapshot.state == .degraded)
        // Discovery alone lists it: no credentials are sent to an unsupported device.
        #expect(await client.requests().isEmpty)
        await #expect(throws: (any Error).self) { _ = try await adapter.execute(.setPower(true), on: device.id) }
        await adapter.stop()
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

    @Test func lightWritesRestateDeviceOnOnlyWhenTheLightAlreadyReportsOn() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let device = try #require(try await adapter.discoverDevices().first)
        #expect(device.state[.power]?.boolValue == true)

        _ = try await adapter.execute(.setBrightness(percent: 37), on: device.id)
        _ = try await adapter.execute(.setColorHSV(hue: 120, saturation: 80, brightness: 55), on: device.id)
        _ = try await adapter.execute(.setColorTemperature(kelvin: 4000, brightness: 60), on: device.id)
        var writes = await server.setDeviceInfoParams
        #expect(writes.count == 3)
        #expect(writes[0] == .object(["brightness": .number(37), "device_on": .bool(true)]))
        #expect(writes[1] == .object([
            "color_temp": .number(0), "hue": .number(120), "saturation": .number(80),
            "brightness": .number(55), "device_on": .bool(true)
        ]))
        #expect(writes[2] == .object(["color_temp": .number(4000), "brightness": .number(60), "device_on": .bool(true)]))

        _ = try await adapter.execute(.setPower(false), on: device.id)
        _ = try await adapter.execute(.setBrightness(percent: 20), on: device.id)
        _ = try await adapter.execute(.setColorHSV(hue: 10, saturation: 20, brightness: nil), on: device.id)
        _ = try await adapter.execute(.setColorTemperature(kelvin: 2700, brightness: nil), on: device.id)
        writes = await server.setDeviceInfoParams
        #expect(writes.count == 7)
        #expect(writes[3] == .object(["device_on": .bool(false)]))
        #expect(writes[4] == .object(["brightness": .number(20)]))
        #expect(writes[5] == .object(["color_temp": .number(0), "hue": .number(10), "saturation": .number(20)]))
        #expect(writes[6] == .object(["color_temp": .number(2700)]))
        #expect(await server.deviceOn == false)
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
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client, discoveryProvider: {
            await discovery.discover()
        })

        try await adapter.start()
        #expect(await adapter.isPollingActive)
        await discovery.setEndpoints([rejectingEndpoint])
        await server.setRejectedHosts(["192.0.2.31"])

        let devices = try await adapter.discoverDevices()
        #expect(devices.map(\.nativeID) == ["fixture-device-id"])
        #expect(await adapter.healthSnapshot.state == .degraded)
        #expect(await adapter.healthSnapshot.tapoDiscoveryIssues?.contains("192.0.2.31: authentication failed") == true)
        await adapter.pollTick()
        #expect(await adapter.healthSnapshot.state == .degraded)
        #expect(await adapter.healthSnapshot.tapoDiscoveryIssues?.contains("192.0.2.31: authentication failed") == true)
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
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client, discoveryProvider: {
            await discovery.discover()
        })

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
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client, discoveryProvider: {
            [endpoint]
        })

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
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client, discoveryProvider: {
            await gate.wait()
            return [endpoint]
        })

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

    @Test func automationSnapshotReadsScheduleCountdownAndAwayModeRules() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let device = try #require(try await adapter.discoverDevices().first)

        let snapshot = try await adapter.automationSnapshot(deviceID: device.id)

        let schedule = try #require(snapshot.schedule)
        #expect(schedule.isEnabled == true)
        #expect(schedule.maximumRules == 32)
        #expect(schedule.rules.count == 1)
        #expect(schedule.rules[0].id == "S0")
        #expect(schedule.rules[0].time == .clock(hour: 7, minute: 0))
        #expect(schedule.rules[0].repeatDays == .everyDay)
        #expect(schedule.rules[0].desiredStates == ["on": .bool(true)])
        let countdown = try #require(snapshot.countdown)
        #expect(countdown.maximumRules == 1)
        #expect(countdown.rules.isEmpty)
        let awayMode = try #require(snapshot.awayMode)
        #expect(awayMode.maximumRules == 1)
        #expect(awayMode.rules.isEmpty)
        let methods = await server.plaintextMethods
        #expect(methods.contains("get_schedule_rules"))
        #expect(methods.contains("get_countdown_rules"))
        #expect(methods.contains("get_antitheft_rules"))
        await adapter.stop()
    }

    @Test func scheduleAutomationOperationsUseReverseEngineeredSmartWireShapes() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let device = try #require(try await adapter.discoverDevices().first)

        let proposed = DeviceScheduleRule(
            time: .clock(hour: 21, minute: 15),
            repeatDays: .weekdays,
            desiredStates: ["on": .bool(false)]
        )
        let added = try await adapter.addScheduleRule(proposed, deviceID: device.id)
        let addedID = try #require(added.id)
        #expect(await server.scheduleRules.count == 2)

        var edited = added
        edited.isEnabled = false
        edited.time = .sunrise(offsetMinutes: -30)
        try await adapter.editScheduleRule(edited, deviceID: device.id)
        try await adapter.setScheduleEnabled(false, deviceID: device.id)
        try await adapter.removeScheduleRules(ids: [addedID], deviceID: device.id)

        #expect(await server.scheduleRules.count == 1)
        #expect(await server.scheduleEnabled == false)
        let requests = await server.automationRequests
        let addParams = try #require(requests.first(where: { $0["method"]?.stringValue == "add_schedule_rule" })?["params"])
        #expect(addParams["id"] == nil)
        #expect(addParams["s_min"] == .number(1275))
        #expect(addParams["week_day"] == .number(62))
        #expect(addParams["mode"] == .string("repeat"))
        #expect(addParams["desired_states"] == .object(["on": .bool(false)]))
        #expect(addParams["year"] == .number(1970))
        let editParams = try #require(requests.first(where: { $0["method"]?.stringValue == "edit_schedule_rule" })?["params"])
        #expect(editParams["id"] == .string(addedID))
        #expect(editParams["enable"] == .bool(false))
        #expect(editParams["s_type"] == .string("sunrise"))
        #expect(editParams["time_offset"] == .number(-30))
        let removeParams = try #require(requests.first(where: { $0["method"]?.stringValue == "remove_schedule_rules" })?["params"])
        #expect(removeParams["remove_all"] == .bool(false))
        #expect(removeParams["rule_list"] == .array([.object(["id": .string(addedID)])]))
        let enableParams = try #require(requests.first(where: { $0["method"]?.stringValue == "set_schedule_all_enable" })?["params"])
        #expect(enableParams["enable"] == .bool(false))
        await adapter.stop()
    }

    @Test func countdownReplacementValidatesThenEditsExistingTimer() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let device = try #require(try await adapter.discoverDevices().first)

        let timer = try await adapter.replaceCountdownTimer(
            delaySeconds: 90,
            desiredStates: ["on": .bool(true)],
            deviceID: device.id
        )
        #expect(timer.id == "C1")
        #expect(timer.delaySeconds == 90)
        #expect(timer.remainingSeconds == 90)
        #expect(await server.countdownRules.count == 1)

        var edited = timer
        edited.delaySeconds = 120
        try await adapter.editCountdownTimer(edited, deviceID: device.id)
        try await adapter.removeAllCountdownTimers(deviceID: device.id)
        #expect(await server.countdownRules.isEmpty)

        let requests = await server.automationRequests
        let addIndex = try #require(requests.firstIndex(where: { $0["method"]?.stringValue == "add_countdown_rule" }))
        let addParams = try #require(requests[addIndex]["params"])
        #expect(addParams["delay"] == .number(90))
        #expect(addParams["enable"] == .bool(true))
        #expect(addParams["desired_states"] == .object(["on": .bool(true)]))
        let editParams = try #require(requests.first(where: { $0["method"]?.stringValue == "edit_countdown_rule" })?["params"])
        #expect(editParams["id"] == .string("C1"))
        #expect(editParams["delay"] == .number(120))

        // Replacing with an existing timer present must edit it in place and
        // only remove extra timers after the edit succeeds, never remove all first.
        let replaced = try await adapter.replaceCountdownTimer(
            delaySeconds: 45,
            desiredStates: ["on": .bool(false)],
            deviceID: device.id
        )
        #expect(replaced.id == "C1")
        #expect(await server.countdownRules.count == 1)
        let laterRequests = Array(await server.automationRequests.dropFirst(requests.count))
        let replaceEditIndex = try #require(laterRequests.firstIndex(where: { $0["method"]?.stringValue == "edit_countdown_rule" }))
        let replaceEditParams = try #require(laterRequests[replaceEditIndex]["params"])
        #expect(replaceEditParams["id"] == .string("C1"))
        #expect(replaceEditParams["delay"] == .number(45))
        await adapter.stop()
    }

    @Test func awayModeOperationsUseAntitheftWireShapes() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let device = try #require(try await adapter.discoverDevices().first)

        let proposed = DeviceAwayModeRule(
            startTime: .sunset(offsetMinutes: -15),
            endTime: .sunrise(offsetMinutes: 30),
            repeatDays: .weekend,
            frequency: nil
        )
        let added = try await adapter.addAwayModeRule(proposed, deviceID: device.id)
        let addedID = try #require(added.id)
        try await adapter.setAwayModeEnabled(true, deviceID: device.id)
        #expect(await server.awayModeRules.count == 1)
        #expect(await server.awayModeEnabled == true)

        var edited = added
        edited.isEnabled = false
        edited.frequency = 7
        try await adapter.editAwayModeRule(edited, deviceID: device.id)
        try await adapter.removeAwayModeRules(ids: [addedID], deviceID: device.id)
        #expect(await server.awayModeRules.isEmpty)

        let requests = await server.automationRequests
        let addParams = try #require(requests.first(where: { $0["method"]?.stringValue == "add_antitheft_rule" })?["params"])
        #expect(addParams["id"] == nil)
        #expect(addParams["start_time_type"] == .string("sunset"))
        #expect(addParams["start_time_offset"] == .number(-15))
        #expect(addParams["end_time_type"] == .string("sunrise"))
        #expect(addParams["end_time_offset"] == .number(30))
        #expect(addParams["week_day"] == .number(65))
        #expect(addParams["frequency"] == .number(5))
        let editParams = try #require(requests.first(where: { $0["method"]?.stringValue == "edit_antitheft_rule" })?["params"])
        #expect(editParams["id"] == .string(addedID))
        #expect(editParams["enable"] == .bool(false))
        #expect(editParams["frequency"] == .number(7))
        let enableParams = try #require(requests.first(where: { $0["method"]?.stringValue == "set_antitheft_all_enable" })?["params"])
        #expect(enableParams["enable"] == .bool(true))
        let removeParams = try #require(requests.first(where: { $0["method"]?.stringValue == "remove_antitheft_rules" })?["params"])
        #expect(removeParams["remove_all"] == .bool(false))
        #expect(removeParams["rule_list"] == .array([.object(["id": .string(addedID)])]))
        await adapter.stop()
    }

    @Test func automationOperationsRejectDevicesWithoutTheComponent() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials, personality: .hub)
        let (adapter, _) = try await makeAdapter(server: server, deviceType: "SMART.TAPOHUB", deviceModel: "H100", deviceID: "fixture-hub-id")
        try await adapter.start()
        let device = try #require(try await adapter.discoverDevices().first)

        do {
            _ = try await adapter.automationSnapshot(deviceID: device.id)
            Issue.record("automation snapshot unexpectedly succeeded for a hub with no automation components")
        } catch TapoTransportError.unsupported {
        } catch {
            Issue.record("automation snapshot failed with an unexpected error: \(error)")
        }
        await adapter.stop()
    }

    @Test func lostAddScheduleRuleResponseReconcilesWithoutReplayingTheAdd() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let device = try #require(try await adapter.discoverDevices().first)
        let before = await server.scheduleRules.count

        await server.setLoseNextAddScheduleRuleResponse()
        let proposed = DeviceScheduleRule(
            time: .clock(hour: 21, minute: 15),
            repeatDays: .weekdays,
            desiredStates: ["on": .bool(false)]
        )
        let added = try await adapter.addScheduleRule(proposed, deviceID: device.id)

        // The add reached the device even though no id came back: the adapter
        // re-reads the rule list and adopts the device-assigned id instead of
        // replaying a non-idempotent add.
        #expect(added.id == "S2")
        #expect(await server.scheduleRules.count == before + 1)
        let methods = await server.plaintextMethods
        #expect(methods.filter { $0 == "add_schedule_rule" }.count == 1)
        #expect(methods.contains("get_schedule_rules"))
        await adapter.stop()
    }

    @Test func lostAddScheduleRuleThatDidNotLandThrowsWithoutRetrying() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let (adapter, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let device = try #require(try await adapter.discoverDevices().first)
        let before = await server.scheduleRules.count

        // The reply is lost and a re-read finds no matching rule (simulated by
        // reconciling against a list that never received the rule): the
        // original error surfaces, and the add is never sent twice.
        await server.setRejectAddScheduleRuleWithoutStoring()
        let proposed = DeviceScheduleRule(
            time: .clock(hour: 22, minute: 0),
            repeatDays: .weekdays,
            desiredStates: ["on": .bool(false)]
        )
        do {
            _ = try await adapter.addScheduleRule(proposed, deviceID: device.id)
            Issue.record("An ambiguous add with no stored rule must not report success")
        } catch {
        }
        #expect(await server.scheduleRules.count == before)
        let methods = await server.plaintextMethods
        #expect(methods.filter { $0 == "add_schedule_rule" }.count == 1)
        await adapter.stop()
    }

    @Test func removingSavedTapoHostUpdatesPersistenceAndStopsProbingIt() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "fixture-password")
        let store = InMemoryCredentialStore()
        try await store.setValue(credentials, for: .integration(.tapo, account: "default", kind: "cloud-credentials"))
        let persistence = try PersistenceController()
        let instance = IntegrationInstance(id: "tapo-remove-host", kind: .tapo, displayName: "Fixture")
        try await persistence.saveIntegration(instance)
        let controller = HomeController(persistence: persistence, credentialStore: store)
        try await controller.start()
        let endpoint = TapoDiscoveredDevice(host: "192.0.2.30", discoveryPort: 20002, deviceType: "SMART.TAPOBULB",
                                            deviceID: "fixture-device-id", encryptionType: .klap, loginVersion: 2)
        let server = TapoKlapSmartFixtureDevice(credentials: credentials)
        let client = ScriptedHTTPClient { try await server.handle($0) }
        let discovery = MutableTapoDiscovery(endpoints: [endpoint])
        let adapter = TapoAdapter(instance: instance, credentialStore: store, httpClient: client,
                                  unicastDiscovery: { await discovery.probe($0) }, discoveryProvider: { await discovery.discover() })
        await controller.registerAdapter(adapter)
        try await adapter.start()

        try await controller.addTapoManualHost(id: instance.id, host: "192.168.1.31")
        let saved = try #require(try await persistence.integrations().first)
        #expect(saved.config["manualHosts"]?.contains("192.168.1.31") == true)
        try await adapter.refreshAll()
        #expect(await discovery.probeHosts.contains("192.168.1.31"))
        for _ in 0..<100 {
            if try await persistence.devices().contains(where: { $0.metadata["host"] == endpoint.host }) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(try await persistence.devices().contains { $0.metadata["host"] == endpoint.host })

        try await controller.removeTapoHost(id: instance.id, host: "192.168.1.31")

        let persisted = try #require(try await persistence.integrations().first)
        #expect(persisted.config["manualHosts"]?.contains("192.168.1.31") != true)
        // Forgetting an address never forgets already-mapped devices.
        #expect(try await persistence.devices().contains { $0.metadata["host"] == endpoint.host })

        try await adapter.refreshAll()
        #expect(!(await discovery.probeHosts.contains("192.168.1.31")))
        #expect(await discovery.probeHosts.contains(endpoint.host))
        await controller.stop()
    }
}
