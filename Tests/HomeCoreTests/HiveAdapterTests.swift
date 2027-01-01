import Foundation
import Testing
import BigInt
@testable import HomeCore

actor HiveFixtureCloud {
    private var nodesResponse: JSONValue
    private(set) var getAllCount = 0
    private(set) var writeCount = 0
    private var failAllRequests = false
    private var unauthorizedAllRequests = false
    private var dropScheduleWrites = false
    private var holidayResponse: JSONValue = .object([
        "active": .bool(false),
        "enabled": .bool(false),
        "start": .null,
        "end": .null,
        "temperature": .number(7)
    ])
    private var dropHolidayWrites = false
    private var unauthorizedNextHolidayRequest = false
    private(set) var holidayGetCount = 0
    private(set) var holidayWriteCount = 0
    private(set) var holidayDeleteCount = 0

    init() throws {
        nodesResponse = try JSONValue.decode(string: HiveDeviceMapperTests.fixture)
    }

    func setFailAllRequests(_ value: Bool) {
        failAllRequests = value
    }

    func setUnauthorizedAllRequests(_ value: Bool) {
        unauthorizedAllRequests = value
    }

    func replaceNodesResponse(_ response: JSONValue) {
        nodesResponse = response
    }

    func setDropScheduleWrites(_ value: Bool) {
        dropScheduleWrites = value
    }

    func replaceHolidayModeResponse(_ response: JSONValue) {
        holidayResponse = response
    }

    func setDropHolidayWrites(_ value: Bool) {
        dropHolidayWrites = value
    }

    func setUnauthorizedNextHolidayRequest() {
        unauthorizedNextHolidayRequest = true
    }

    func setUserTemperatureUnit(_ unit: String) {
        guard var root = nodesResponse.objectValue, var user = root["user"]?.objectValue else { return }
        user["temperatureUnit"] = .string(unit)
        root["user"] = .object(user)
        nodesResponse = .object(root)
    }

    func setProductPropsValue(productID: String, key: String, value: JSONValue) {
        guard var root = nodesResponse.objectValue,
              var products = root["products"]?.arrayValue,
              let index = products.firstIndex(where: { $0["id"]?.stringValue == productID }),
              var product = products[index].objectValue,
              var props = product["props"]?.objectValue else {
            return
        }
        props[key] = value
        product["props"] = .object(props)
        products[index] = .object(product)
        root["products"] = .array(products)
        nodesResponse = .object(root)
    }

    func setProductStateValue(productID: String, key: String, value: JSONValue) {
        setProductState(productID: productID, key: key, value: value)
    }

    func removeProductStateValue(productID: String, key: String) {
        guard var root = nodesResponse.objectValue,
              var products = root["products"]?.arrayValue,
              let index = products.firstIndex(where: { $0["id"]?.stringValue == productID }),
              var product = products[index].objectValue,
              var state = product["state"]?.objectValue else {
            return
        }
        state.removeValue(forKey: key)
        product["state"] = .object(state)
        products[index] = .object(product)
        root["products"] = .array(products)
        nodesResponse = .object(root)
    }

    func setDeviceOnline(deviceID: String, online: Bool) {
        guard var root = nodesResponse.objectValue,
              var devices = root["devices"]?.arrayValue,
              let index = devices.firstIndex(where: { $0["id"]?.stringValue == deviceID }),
              var device = devices[index].objectValue,
              var props = device["props"]?.objectValue else {
            return
        }
        props["online"] = .bool(online)
        device["props"] = .object(props)
        devices[index] = .object(device)
        root["devices"] = .array(devices)
        nodesResponse = .object(root)
    }

    func handle(_ request: HTTPRequest) throws -> HTTPResponse {
        if unauthorizedAllRequests, request.url.path.hasPrefix("/1.0/") {
            return HTTPResponse(statusCode: 401, headers: [:], body: Data("synthetic authentication failure".utf8))
        }
        if unauthorizedNextHolidayRequest, request.url.path == "/1.0/holiday-mode" {
            unauthorizedNextHolidayRequest = false
            return HTTPResponse(statusCode: 401, headers: [:], body: Data("synthetic holiday authentication failure".utf8))
        }
        if failAllRequests {
            return HTTPResponse(statusCode: 500, headers: [:], body: Data("synthetic outage".utf8))
        }
        if request.url.path == "/1.0/holiday-mode" {
            switch request.method {
            case .get:
                holidayGetCount += 1
                return try jsonResponse(holidayResponse)
            case .post:
                holidayWriteCount += 1
                guard let body = request.body,
                      let object = try JSONValue.decode(data: body).objectValue,
                      object["start"] != nil,
                      object["end"] != nil,
                      object["temperature"] != nil else {
                    return HTTPResponse(statusCode: 400, headers: [:], body: Data())
                }
                if !dropHolidayWrites {
                    holidayResponse = .object([
                        "active": .bool(false),
                        "enabled": .bool(true),
                        "start": object["start"] ?? .null,
                        "end": object["end"] ?? .null,
                        "temperature": object["temperature"] ?? .null
                    ])
                }
                return try jsonResponse(.object([:]))
            case .delete:
                holidayDeleteCount += 1
                guard let body = request.body,
                      let object = try JSONValue.decode(data: body).objectValue,
                      object.isEmpty else {
                    return HTTPResponse(statusCode: 400, headers: [:], body: Data())
                }
                if !dropHolidayWrites {
                    holidayResponse = .object([
                        "active": .bool(false),
                        "enabled": .bool(false),
                        "start": .null,
                        "end": .null,
                        "temperature": holidayResponse["temperature"] ?? .number(7)
                    ])
                }
                return try jsonResponse(.object([:]))
            default:
                return HTTPResponse(statusCode: 405, headers: [:], body: Data())
            }
        }
        if request.method == .get && request.url.path == "/1.0/nodes/all" {
            getAllCount += 1
            return try jsonResponse(nodesResponse)
        }
        if request.method == .post && request.url.path.hasPrefix("/1.0/nodes/") {
            writeCount += 1
            guard let body = request.body,
                  let object = try JSONValue.decode(data: body).objectValue else {
                return HTTPResponse(statusCode: 400, headers: [:], body: Data())
            }
            let components = request.url.path.split(separator: "/").map(String.init)
            guard let nodeID = components.last else {
                return HTTPResponse(statusCode: 404, headers: [:], body: Data())
            }
            for (key, value) in object where !(dropScheduleWrites && key == "schedule") {
                setProductState(productID: nodeID, key: key, value: value)
            }
            return try jsonResponse(.object([:]))
        }
        return HTTPResponse(statusCode: 404, headers: [:], body: Data())
    }

    func productState(productID: String, key: String) -> JSONValue? {
        nodesResponse["products"]?.arrayValue?.first { $0["id"]?.stringValue == productID }?["state"]?[key]
    }

    func productProps(productID: String, key: String) -> JSONValue? {
        nodesResponse["products"]?.arrayValue?.first { $0["id"]?.stringValue == productID }?["props"]?[key]
    }

    private func setProductState(productID: String, key: String, value: JSONValue) {
        guard var root = nodesResponse.objectValue,
              var products = root["products"]?.arrayValue,
              let index = products.firstIndex(where: { $0["id"]?.stringValue == productID }),
              var product = products[index].objectValue else {
            return
        }
        if key == "autoBoost" {
            // Live evidence: the setting echoes in state.autoBoost
            // ("ENABLED"/"DISABLED"). props.autoBoost.active is a separate
            // transient firing signal the device drives itself.
            guard var state = product["state"]?.objectValue else { return }
            state["autoBoost"] = value
            product["state"] = .object(state)
        } else {
            guard var state = product["state"]?.objectValue else { return }
            state[key] = value
            product["state"] = .object(state)
        }
        products[index] = .object(product)
        root["products"] = .array(products)
        nodesResponse = .object(root)
    }
}

actor HiveAdapterEventCollector {
    private(set) var events: [AdapterEvent] = []
    func append(_ event: AdapterEvent) {
        events.append(event)
    }
}


actor HiveSMSRaceTracker {
    private(set) var started = false
    func markStarted() {
        started = true
    }
}

struct HiveAdapterTests {
    private static let username = "hive-fixture@example.com"
    private static let password = "hive-fixture-password"

    private func makeAdapter(server: HiveFixtureCloud, tokenCreatedAt: Date = Date(), cognitoHandler: (@Sendable (HTTPRequest) async throws -> HTTPResponse)? = nil, pollInterval: TimeInterval = 120, dateProvider: @escaping @Sendable () -> Date = Date.init) async throws -> (HiveAdapter, ScriptedHTTPClient, InMemoryCredentialStore) {
        let client = ScriptedHTTPClient { request in
            if request.url.host == "cognito-idp.eu-west-1.amazonaws.com", let cognitoHandler {
                return try await cognitoHandler(request)
            }
            return try await server.handle(request)
        }
        let store = InMemoryCredentialStore()
        let deviceCredentials = HiveDeviceCredentials(deviceGroupKey: "eu-west-1_fixture", deviceKey: "fixture-device-key", devicePassword: "fixture-device-password")
        let session = HiveStoredSession(
            username: Self.username,
            password: Self.password,
            tokens: HiveTokenSet(idToken: "fixture-id-token", accessToken: "fixture-access-token", refreshToken: "fixture-refresh-token", expiresIn: 3600, createdAt: tokenCreatedAt),
            deviceCredentials: deviceCredentials
        )
        try await store.setValue(session, for: .integration(.hive, account: "default", kind: "session"))
        let instance = IntegrationInstance(id: "hive-test", kind: .hive, displayName: "Hive Test")
        let adapter = HiveAdapter(
            instance: instance,
            credentialStore: store,
            httpClient: client,
            configurationProvider: {
                HiveLoginConfiguration(poolID: "eu-west-1_fixture", clientID: "fixture-client", region: "eu-west-1")
            },
            dateProvider: dateProvider,
            sleep: { _ in },
            requestedSmallA: BigUInt(1),
            pollInterval: pollInterval
        )
        return (adapter, client, store)
    }

    private func makeStartedColourLight(server: HiveFixtureCloud) async throws -> (HiveAdapter, ScriptedHTTPClient, Device) {
        let (adapter, client, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let colourLight = try #require(devices.first { $0.nativeID == "light-colour-synthetic-1" })
        return (adapter, client, colourLight)
    }

    private func colourLightPostBody(client: ScriptedHTTPClient) async throws -> JSONValue {
        let post = try #require(await client.requests().last { $0.method == .post && $0.url.path == "/1.0/nodes/colourtuneablelight/light-colour-synthetic-1" })
        return try JSONValue.decode(data: try #require(post.body))
    }

    private func expectExactHSVCommandBody(_ body: JSONValue, hue: Int, saturation: Int, value: String) {
        #expect(body.objectValue == [
            "colourMode": .string("COLOUR"),
            "hue": .string(String(hue)),
            "saturation": .string(String(saturation)),
            "value": .string(value)
        ])
        #expect(body["brightness"] == nil)
    }

    private func rawSchedule(value: JSONValue, starts: [Int] = [300, 960]) -> JSONValue {
        .object(HiveScheduleDay.allCases.map { day in
            (day.rawValue, .array(starts.map { start in
                .object([
                    "start": .number(Double(start)),
                    "value": value
                ])
            }))
        })
    }


    private func isoDate(_ string: String) -> Date {
        ISO8601DateFormatter().date(from: string)!
    }

    private func heatingSchedule(targetCelsius: Double, starts: [Int] = [300, 960]) throws -> HiveWeeklySchedule {
        let slots = starts.map { HiveScheduleSlot(startMinute: $0, value: .heating(targetCelsius: targetCelsius)) }
        return try HiveWeeklySchedule(
            kind: .heating,
            timeZoneIdentifier: "Europe/London",
            days: Dictionary(uniqueKeysWithValues: HiveScheduleDay.allCases.map { ($0, slots) })
        )
    }

    private func hotWaterSchedule(isOn: Bool, starts: [Int] = [300, 960]) throws -> HiveWeeklySchedule {
        let slots = starts.map { HiveScheduleSlot(startMinute: $0, value: .hotWater(isOn: isOn)) }
        return try HiveWeeklySchedule(
            kind: .hotWater,
            timeZoneIdentifier: "Europe/London",
            days: Dictionary(uniqueKeysWithValues: HiveScheduleDay.allCases.map { ($0, slots) })
        )
    }



    @Test func scheduleNowNextLaterUsesLocalWeekSlotsAndExactBoundaries() throws {
        let schedule = try heatingSchedule(targetCelsius: 20)

        let midday = try #require(schedule.nowNextLater(at: isoDate("2025-01-06T12:00:00Z")))
        #expect(midday.now.day == .monday)
        #expect(midday.now.slot.startMinute == 300)
        #expect(midday.now.startsAt == isoDate("2025-01-06T05:00:00Z"))
        #expect(midday.now.endsAt == isoDate("2025-01-06T16:00:00Z"))
        #expect(midday.next.day == .monday)
        #expect(midday.next.slot.startMinute == 960)
        #expect(midday.next.endsAt == isoDate("2025-01-07T05:00:00Z"))
        #expect(midday.later.day == .tuesday)
        #expect(midday.later.startsAt == isoDate("2025-01-07T05:00:00Z"))
        #expect(midday.later.endsAt == isoDate("2025-01-07T16:00:00Z"))

        let boundary = try #require(schedule.nowNextLater(at: isoDate("2025-01-06T16:00:00Z")))
        #expect(boundary.now.slot.startMinute == 960)
        #expect(boundary.now.startsAt == isoDate("2025-01-06T16:00:00Z"))
        #expect(boundary.next.day == .tuesday)
        #expect(boundary.next.startsAt == isoDate("2025-01-07T05:00:00Z"))
    }

    @Test func scheduleNowNextLaterWrapsAcrossMidnightAndWeeks() throws {
        let schedule = try heatingSchedule(targetCelsius: 20)

        let earlyMonday = try #require(schedule.nowNextLater(at: isoDate("2025-01-06T04:00:00Z")))
        #expect(earlyMonday.now.day == .sunday)
        #expect(earlyMonday.now.slot.startMinute == 960)
        #expect(earlyMonday.now.startsAt == isoDate("2025-01-05T16:00:00Z"))
        #expect(earlyMonday.now.endsAt == isoDate("2025-01-06T05:00:00Z"))
        #expect(earlyMonday.next.day == .monday)
        #expect(earlyMonday.next.startsAt == isoDate("2025-01-06T05:00:00Z"))

        let earlySunday = try #require(schedule.nowNextLater(at: isoDate("2025-01-12T04:00:00Z")))
        #expect(earlySunday.now.day == .saturday)
        #expect(earlySunday.now.startsAt == isoDate("2025-01-11T16:00:00Z"))
        #expect(earlySunday.next.day == .sunday)
        #expect(earlySunday.next.startsAt == isoDate("2025-01-12T05:00:00Z"))
    }

    @Test func scheduleNowNextLaterPrefersRealSlotWhenSpringForwardCollapsesMinutes() throws {
        let collisionSlots = [
            HiveScheduleSlot(startMinute: 60, value: .heating(targetCelsius: 18)),
            HiveScheduleSlot(startMinute: 120, value: .heating(targetCelsius: 21))
        ]
        let schedule = try HiveWeeklySchedule(
            kind: .heating,
            timeZoneIdentifier: "Europe/London",
            days: Dictionary(uniqueKeysWithValues: HiveScheduleDay.allCases.map { ($0, collisionSlots) })
        )
        let query = isoDate("2025-03-30T01:30:00Z")

        let progression = try #require(schedule.nowNextLater(at: query))

        #expect(progression.now.day == .sunday)
        #expect(progression.now.slot.startMinute == 120)
        #expect(progression.now.startsAt == isoDate("2025-03-30T01:00:00Z"))
        #expect(progression.now.endsAt == isoDate("2025-03-31T00:00:00Z"))
        #expect(progression.next.slot.startMinute == 60)
        #expect(progression.next.startsAt == isoDate("2025-03-31T00:00:00Z"))
        #expect(progression.now.endsAt > progression.now.startsAt)
    }

    @Test func scheduleNowNextLaterStaysChronologicalAcrossClockChanges() throws {
        let schedule = try heatingSchedule(targetCelsius: 20, starts: [60, 120, 180, 960])
        let queries = [
            "2025-03-29T12:00:00Z",
            "2025-03-30T00:30:00Z",
            "2025-03-30T01:30:00Z",
            "2025-10-25T12:00:00Z",
            "2025-10-26T00:30:00Z",
            "2025-10-26T01:30:00Z"
        ]

        for queryString in queries {
            let query = isoDate(queryString)
            let progression = try #require(schedule.nowNextLater(at: query))
            #expect(progression.now.startsAt <= query)
            #expect(progression.now.startsAt < progression.next.startsAt)
            #expect(progression.next.startsAt < progression.later.startsAt)
            #expect(progression.now.endsAt == progression.next.startsAt)
            #expect(progression.next.endsAt == progression.later.startsAt)
        }
    }

    @Test func heatingScheduleReadsCanonicalCelsiusAndAccountTimezone() async throws {
        let server = try HiveFixtureCloud()
        await server.setProductStateValue(productID: "heating-synthetic-1", key: "schedule", value: rawSchedule(value: .object(["target": .number(20)])))
        let (adapter, _, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let heating = try #require(devices.first { $0.nativeID == "heating-synthetic-1" })

        let schedule = try await adapter.heatingSchedule(deviceID: heating.id)
        #expect(schedule.kind == .heating)
        #expect(schedule.timeZoneIdentifier == "Europe/London")
        #expect(schedule.days[.monday]?.count == 2)
        #expect(schedule.days[.monday]?.first?.startMinute == 300)
        #expect(schedule.days[.monday]?.first?.value == .heating(targetCelsius: 20))
        await adapter.stop()
    }


    @Test func pyhiveAnonymizedFixtureSchedulesDecodeForHeatingTRVAndHotWater() async throws {
        let server = try HiveFixtureCloud()
        let fixtureURL = try #require(Bundle.module.url(forResource: "nodes-all-pyhive-1-0-10-anonymized", withExtension: "json", subdirectory: "Fixtures/hive"))
        let response = try JSONValue.decode(data: Data(contentsOf: fixtureURL))
        await server.replaceNodesResponse(response)
        let (adapter, _, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let heating = try #require(devices.first { $0.nativeID == "heating-0000-0000-0000-000000000001" })
        let trv = try #require(devices.first { $0.nativeID == "trv-0000-0000-0000-000000000001" })
        let hotWater = try #require(devices.first { $0.nativeID == "hotwater-0000-0000-0000-000000000001" })

        let heatingSchedule = try await adapter.heatingSchedule(deviceID: heating.id)
        #expect(heatingSchedule.timeZoneIdentifier == "Europe/London")
        #expect(heatingSchedule.days[.monday]?.map(\.startMinute) == [300, 960])
        #expect(heatingSchedule.days[.monday]?.first?.value == .heating(targetCelsius: 20))

        let trvSchedule = try await adapter.heatingSchedule(deviceID: trv.id)
        #expect(trvSchedule.days[.monday]?.map(\.startMinute) == [420, 1080, 1260, 1380])
        #expect(trvSchedule.days[.monday]?.first?.value == .heating(targetCelsius: 7))

        let hotWaterSchedule = try await adapter.hotWaterSchedule(deviceID: hotWater.id)
        #expect(hotWaterSchedule.days[.monday]?.first?.startMinute == 405)
        #expect(hotWaterSchedule.days[.monday]?.first?.value == .hotWater(isOn: true))
        await adapter.stop()
    }

    @Test func replaceHeatingSchedulePostsWholeWeekAndVerifiesRefresh() async throws {
        let server = try HiveFixtureCloud()
        await server.setProductStateValue(productID: "heating-synthetic-1", key: "schedule", value: rawSchedule(value: .object(["target": .number(20)])))
        let (adapter, client, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let heating = try #require(devices.first { $0.nativeID == "heating-synthetic-1" })
        let replacement = try heatingSchedule(targetCelsius: 21.5, starts: [960, 300])
        let getAllCountBeforeWrite = await server.getAllCount

        let refreshedHeating = try await adapter.replaceHeatingSchedule(deviceID: heating.id, with: replacement)

        #expect(refreshedHeating.id == heating.id)
        #expect(await server.writeCount == 1)
        // One forced read validates current product context before the write;
        // another forced read performs exact post-write verification. Neither
        // may be satisfied by the adapter's ordinary short-interval cache.
        #expect(await server.getAllCount == getAllCountBeforeWrite + 2)
        let requests = await client.requests()
        let write = try #require(requests.last { $0.method == .post && $0.url.path == "/1.0/nodes/heating/heating-synthetic-1" })
        let body = try JSONValue.decode(data: try #require(write.body))
        let monday = try #require(body["schedule"]?["monday"]?.arrayValue)
        #expect(monday.count == 2)
        #expect(monday[0]["start"]?.intValue == 300)
        #expect(monday[0]["value"]?["target"]?.doubleValue == 21.5)
        #expect(monday[1]["start"]?.intValue == 960)
        let verified = try await adapter.heatingSchedule(deviceID: heating.id)
        #expect(verified.days[.monday]?.first?.value == .heating(targetCelsius: 21.5))
        await adapter.stop()
    }


    @Test func scheduleReplacementValidatesFreshlyRefreshedOfflineDevice() async throws {
        let server = try HiveFixtureCloud()
        await server.setProductStateValue(productID: "heating-synthetic-1", key: "schedule", value: rawSchedule(value: .object(["target": .number(20)])))
        let (adapter, _, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let heating = try #require(devices.first { $0.nativeID == "heating-synthetic-1" })
        #expect(heating.connectivity == .online)

        // The destructive write path must not validate against this just-read
        // discovery snapshot if Hive reports the device offline immediately
        // before replacement. Its own forced pre-write read must win.
        await server.setDeviceOnline(deviceID: "thermostat-synthetic-1", online: false)
        do {
            try await adapter.replaceHeatingSchedule(deviceID: heating.id, with: heatingSchedule(targetCelsius: 21.5))
            Issue.record("Expected freshly offline schedule replacement to be rejected")
        } catch let error as HomeCoreError {
            guard case .deviceUnavailable = error else {
                Issue.record("Expected deviceUnavailable, got \(error)")
                return
            }
        }
        #expect(await server.writeCount == 0)
        await adapter.stop()
    }

    @Test func scheduleWriteFailsWhenHiveAcceptsButDoesNotStoreIt() async throws {
        let server = try HiveFixtureCloud()
        await server.setProductStateValue(productID: "heating-synthetic-1", key: "schedule", value: rawSchedule(value: .object(["target": .number(20)])))
        await server.setDropScheduleWrites(true)
        let (adapter, _, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let heating = try #require(devices.first { $0.nativeID == "heating-synthetic-1" })

        do {
            try await adapter.replaceHeatingSchedule(deviceID: heating.id, with: heatingSchedule(targetCelsius: 21.5))
            Issue.record("Expected schedule verification failure")
        } catch let error as HiveError {
            #expect(String(describing: error).contains("verification did not match"))
        }
        #expect(await server.writeCount == 1)
        await adapter.stop()
    }


    @Test func scheduleVerificationNormalizationDropsUpstreamExtraKeysAndSortsSlots() throws {
        var raw = rawSchedule(value: .object(["target": .number(21.5), "upstreamValueNoise": .bool(true)]), starts: [960, 300])
        if var scheduleObject = raw.objectValue {
            scheduleObject["weekNoise"] = .bool(true)
            for day in HiveScheduleDay.allCases {
                scheduleObject[day.rawValue] = scheduleObject[day.rawValue]?.arrayValue.map { slots in
                    .array(slots.map { slot in
                        guard var object = slot.objectValue else { return slot }
                        object["upstreamSlotNoise"] = .bool(true)
                        return .object(object)
                    })
                }
            }
            raw = .object(scheduleObject)
        }
        let product = JSONValue.object(["state": .object(["schedule": raw])])
        let normalized = try HiveScheduleCodec.normalizedWireObject(product: product, kind: .heating)
        let expected = try HiveScheduleCodec.wireObject(schedule: heatingSchedule(targetCelsius: 21.5, starts: [960, 300]), temperatureUnit: "C")
        #expect(normalized == expected)
    }

    @Test func replaceHotWaterSchedulePostsOnOffWholeWeekAndVerifiesRefresh() async throws {
        let server = try HiveFixtureCloud()
        await server.setProductStateValue(productID: "hotwater-synthetic-1", key: "schedule", value: rawSchedule(value: .object(["status": .string("OFF")]), starts: [300, 600]))
        let (adapter, client, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let hotWater = try #require(devices.first { $0.nativeID == "hotwater-synthetic-1" })
        let replacement = try hotWaterSchedule(isOn: true, starts: [600, 300])

        let refreshedHotWater = try await adapter.replaceHotWaterSchedule(deviceID: hotWater.id, with: replacement)

        #expect(refreshedHotWater.id == hotWater.id)
        #expect(await server.writeCount == 1)
        let requests = await client.requests()
        let write = try #require(requests.last { $0.method == .post && $0.url.path == "/1.0/nodes/hotwater/hotwater-synthetic-1" })
        let body = try JSONValue.decode(data: try #require(write.body))
        let monday = try #require(body["schedule"]?["monday"]?.arrayValue)
        #expect(monday[0]["start"]?.intValue == 300)
        #expect(monday[0]["value"]?["status"]?.stringValue == "ON")
        let verified = try await adapter.hotWaterSchedule(deviceID: hotWater.id)
        #expect(verified.days[.monday]?.first?.value == .hotWater(isOn: true))
        await adapter.stop()
    }

    @Test func fahrenheitHeatingSchedulesConvertOnlyAtTheWireBoundary() async throws {
        let server = try HiveFixtureCloud()
        await server.setUserTemperatureUnit("F")
        await server.setProductStateValue(productID: "heating-synthetic-1", key: "schedule", value: rawSchedule(value: .object(["target": .number(69)])))
        let (adapter, client, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let heating = try #require(devices.first { $0.nativeID == "heating-synthetic-1" })

        let schedule = try await adapter.heatingSchedule(deviceID: heating.id)
        #expect(schedule.days[.monday]?.first?.value == .heating(targetCelsius: (69.0 - 32.0) * 5.0 / 9.0))
        try await adapter.replaceHeatingSchedule(deviceID: heating.id, with: schedule)

        let requests = await client.requests()
        let write = try #require(requests.last { $0.method == .post && $0.url.path == "/1.0/nodes/heating/heating-synthetic-1" })
        let body = try JSONValue.decode(data: try #require(write.body))
        #expect(body["schedule"]?["monday"]?.arrayValue?.first?["value"]?["target"]?.doubleValue == 69)
        await adapter.stop()
    }

    @Test func scheduleValidationRejectsDuplicateStartsWrongValueKindsAndOutOfRangeTargets() async throws {
        #expect(throws: HiveScheduleValidationError.duplicateStartMinute(.monday, 300)) {
            _ = try heatingSchedule(targetCelsius: 20, starts: [300, 300])
        }
        let hotWaterDays = try hotWaterSchedule(isOn: true).days
        #expect(throws: HiveScheduleValidationError.mismatchedValueKind(.monday, 300)) {
            _ = try HiveWeeklySchedule(kind: .heating, timeZoneIdentifier: "Europe/London", days: hotWaterDays)
        }
        let encoded = try JSONEncoder().encode(heatingSchedule(targetCelsius: 20))
        var encodedObject = try #require(JSONValue.decode(data: encoded).objectValue)
        encodedObject.removeValue(forKey: "sunday")
        #expect(throws: HiveScheduleValidationError.missingDay(.sunday)) {
            _ = try JSONDecoder().decode(HiveWeeklySchedule.self, from: JSONValue.object(encodedObject).encodedData())
        }

        let server = try HiveFixtureCloud()
        await server.setProductStateValue(productID: "heating-synthetic-1", key: "schedule", value: rawSchedule(value: .object(["target": .number(20)])))
        let (adapter, _, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let heating = try #require(devices.first { $0.nativeID == "heating-synthetic-1" })
        do {
            try await adapter.replaceHeatingSchedule(deviceID: heating.id, with: heatingSchedule(targetCelsius: 40))
            Issue.record("Expected out-of-range schedule target rejection")
        } catch let error as CommandValidationError {
            #expect(String(describing: error).contains("5...32"))
        }
        await adapter.stop()
    }

    @Test func startUsesStoredSessionAndWholeHomeFixtureWithoutBearerPrefix() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, client, _) = try await makeAdapter(server: server)
        try await adapter.start()

        let devices = try await adapter.discoverDevices()
        #expect(devices.count == 6)
        let requests = await client.requests()
        let firstGet = try #require(requests.first { $0.method == .get && $0.url.path == "/1.0/nodes/all" })
        #expect(header(firstGet, "authorization") == "fixture-id-token")
        #expect(header(firstGet, "authorization")?.hasPrefix("Bearer") == false)
        #expect(header(firstGet, "user-agent") == "Hive/12.04.0 iOS/18.3.1 Apple")
        #expect(firstGet.timeoutInterval == 5)
        #expect(await server.getAllCount == 2)
        try await adapter.refreshAll()
        #expect(await server.getAllCount == 2)
        await adapter.stop()
    }

    @Test func explicitScheduleDataRefreshBypassesPollCoalescing() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, _, _) = try await makeAdapter(server: server)
        try await adapter.start()
        _ = try await adapter.discoverDevices()
        #expect(await server.getAllCount == 2)

        try await adapter.refreshScheduleData()
        #expect(await server.getAllCount == 3)

        // Ordinary adapter refresh remains coalesced for polling/duplicate
        // foreground refresh; only the destructive-schedule path bypasses it.
        try await adapter.refreshAll()
        #expect(await server.getAllCount == 3)
        await adapter.stop()
    }



    @Test func emptyHiveProductOrDeviceDataRequiresReauthentication() async throws {
        let server = try HiveFixtureCloud()
        await server.replaceNodesResponse(.object([
            "user": .object(["temperatureUnit": .string("C")]),
            "products": .array([]),
            "devices": .array([]),
            "actions": .array([])
        ]))
        let (adapter, _, _) = try await makeAdapter(server: server)

        do {
            try await adapter.start()
            Issue.record("Expected empty Hive data to require reauthentication")
        } catch let error as HiveError {
            #expect(error == .reauthenticationRequired)
        }
    }

    @Test func authenticationFailureSuspendsHivePolling() async throws {
        final class MutableDate: @unchecked Sendable {
            var date = Date()
        }
        let mutableDate = MutableDate()
        let server = try HiveFixtureCloud()
        let (adapter, _, _) = try await makeAdapter(server: server, cognitoHandler: { _ in
            HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"__type":"NotAuthorizedException","message":"incorrect username or password"}"#.utf8))
        }, pollInterval: 120, dateProvider: { mutableDate.date })
        try await adapter.start()
        #expect(await adapter.isPollingActive)

        mutableDate.date = mutableDate.date.addingTimeInterval(121)
        await server.setUnauthorizedAllRequests(true)
        let succeeded = await adapter.pollTick()
        #expect(succeeded == false)
        #expect(await adapter.healthSnapshot.state == .needsAuthentication)
        #expect(await adapter.isPollingActive == false)
        await adapter.stop()
    }

    @Test func failedReplacementSignInDoesNotSuspendWorkingHivePolling() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, _, _) = try await makeAdapter(server: server, cognitoHandler: { _ in
            HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"__type":"NotAuthorizedException","message":"incorrect username or password"}"#.utf8))
        })
        try await adapter.start()
        #expect(await adapter.isPollingActive)

        let result = try await adapter.beginAuthentication(.usernamePassword(username: Self.username, password: "mistyped-password"))
        guard case .failed = result else {
            Issue.record("Expected mistyped replacement password to fail, got \(result)")
            return
        }
        #expect(await adapter.healthSnapshot.state == .needsAuthentication)
        #expect(await adapter.isPollingActive)
        await adapter.stop()
    }

    @Test func temporaryCognitoOutageDoesNotSuspendHivePolling() async throws {
        final class MutableDate: @unchecked Sendable {
            var date = Date()
        }
        let mutableDate = MutableDate()
        let server = try HiveFixtureCloud()
        let (adapter, _, _) = try await makeAdapter(server: server, cognitoHandler: { _ in
            HTTPResponse(statusCode: 500, headers: [:], body: Data("synthetic Cognito outage".utf8))
        }, pollInterval: 120, dateProvider: { mutableDate.date })
        try await adapter.start()
        #expect(await adapter.isPollingActive)

        mutableDate.date = mutableDate.date.addingTimeInterval(121)
        await server.setUnauthorizedAllRequests(true)
        let succeeded = await adapter.pollTick()
        #expect(succeeded == false)
        #expect(await adapter.healthSnapshot.state == .offline)
        #expect(await adapter.isPollingActive)
        await adapter.stop()
    }

    @Test func failedWholeHomeRefreshMarksCachedDevicesStaleWithoutClaimingTheyAreOffline() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, _, _) = try await makeAdapter(server: server, pollInterval: 0)
        let collector = HiveAdapterEventCollector()
        let eventStream = adapter.eventStream()
        let observation = Task {
            for await event in eventStream {
                await collector.append(event)
            }
        }
        try await adapter.start()
        _ = try await adapter.discoverDevices()
        var sawInitialDevices = false
        for _ in 0..<50 {
            let events = await collector.events
            if events.contains(where: { event in
                guard case .devicesChanged(let devices) = event else { return false }
                return devices.count == 6
            }) {
                sawInitialDevices = true
                break
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(sawInitialDevices)

        await server.setFailAllRequests(true)
        do {
            try await adapter.refreshAll()
            Issue.record("Expected the synthetic outage to fail refresh")
        } catch {
        }

        var staleDevices: [Device] = []
        for _ in 0..<50 {
            let events = await collector.events
            let changedDevices = events.compactMap { event -> Device? in
                guard case .deviceStateChanged(let device) = event else { return nil }
                return device
            }
            if !changedDevices.isEmpty && changedDevices.allSatisfy({ $0.state.isStale }) {
                staleDevices = changedDevices
                break
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        observation.cancel()

        #expect(!staleDevices.isEmpty)
        #expect(staleDevices.allSatisfy { $0.state.isStale })
        #expect(staleDevices.allSatisfy { $0.connectivity == .online })
        await adapter.stop()
    }

    @Test func heatingCommandsMatchPyhiveWireFieldsAndRefreshAfterWrite() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, client, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let heating = try #require(devices.first { $0.nativeID == "heating-synthetic-1" })

        let result = try await adapter.execute(.setThermostatSetpoint(celsius: 21.5), on: heating.id)
        #expect(result.status == .completed)
        #expect(result.refreshPerformed)
        #expect(await server.productState(productID: "heating-synthetic-1", key: "target")?.stringValue == "21.5")

        _ = try await adapter.execute(.setThermostatMode(.off), on: heating.id)
        #expect(await server.productState(productID: "heating-synthetic-1", key: "mode")?.stringValue == "OFF")

        _ = try await adapter.execute(.startHeatingBoost(minutes: 30, targetCelsius: 22), on: heating.id)
        #expect(await server.productState(productID: "heating-synthetic-1", key: "mode")?.stringValue == "BOOST")
        #expect(await server.productState(productID: "heating-synthetic-1", key: "boost")?.stringValue == "30")
        #expect(await server.productState(productID: "heating-synthetic-1", key: "target")?.stringValue == "22")

        _ = try await adapter.execute(.stopHeatingBoost, on: heating.id)
        #expect(await server.productState(productID: "heating-synthetic-1", key: "mode")?.stringValue == "SCHEDULE")

        let posts = await client.requests().filter { $0.method == .post && $0.url.path == "/1.0/nodes/heating/heating-synthetic-1" }
        #expect(posts.count == 4)
        let boostBody = try JSONValue.decode(data: try #require(posts[2].body))
        #expect(boostBody.objectValue == ["mode": .string("BOOST"), "boost": .string("30"), "target": .string("22")])
        let stopBody = try JSONValue.decode(data: try #require(posts[3].body))
        #expect(stopBody.objectValue == ["mode": .string("SCHEDULE")])
        #expect(await server.writeCount == 4)
        await adapter.stop()
    }

    @Test func heatOnDemandCommandsUseAutoBoostWireFieldAndVerifiedState() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, client, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let heating = try #require(devices.first { $0.nativeID == "heating-synthetic-1" })
        #expect(heating.supports(.heatOnDemand))
        #expect(heating.state[.heatOnDemandEnabled]?.boolValue == false)

        let enableResult = try await adapter.execute(.setHeatOnDemand(true), on: heating.id)
        #expect(enableResult.status == .completed)
        #expect(enableResult.refreshPerformed)
        let enabledAutoBoost = try #require(await server.productState(productID: "heating-synthetic-1", key: "autoBoost"))
        #expect(enabledAutoBoost.stringValue == "ENABLED")
        let reloadedEnabled = try await adapter.discoverDevices().first { $0.nativeID == "heating-synthetic-1" }
        #expect(reloadedEnabled?.state[.heatOnDemandEnabled]?.boolValue == true)

        _ = try await adapter.execute(.setHeatOnDemand(false), on: heating.id)
        let disabledAutoBoost = try #require(await server.productState(productID: "heating-synthetic-1", key: "autoBoost"))
        #expect(disabledAutoBoost.stringValue == "DISABLED")

        let posts = await client.requests().filter { $0.method == .post && $0.url.path == "/1.0/nodes/heating/heating-synthetic-1" }
        #expect(posts.count == 2)
        let enableBody = try JSONValue.decode(data: try #require(posts[0].body))
        #expect(enableBody.objectValue == ["autoBoost": .string("ENABLED")])
        let disableBody = try JSONValue.decode(data: try #require(posts[1].body))
        #expect(disableBody.objectValue == ["autoBoost": .string("DISABLED")])
        #expect(await server.writeCount == 2)
        await adapter.stop()
    }



    @Test func offlineDevicesRejectWritesWithoutCallingHive() async throws {
        let server = try HiveFixtureCloud()
        await server.setDeviceOnline(deviceID: "thermostat-synthetic-1", online: false)
        let (adapter, _, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let heating = try #require(devices.first { $0.nativeID == "heating-synthetic-1" })
        #expect(heating.connectivity == .offline)

        do {
            _ = try await adapter.execute(.setThermostatMode(.off), on: heating.id)
            Issue.record("Expected an offline device write to be rejected")
        } catch let error as HomeCoreError {
            guard case .deviceUnavailable = error else {
                Issue.record("Expected deviceUnavailable, got \(error)")
                return
            }
        }
        #expect(await server.writeCount == 0)
        await adapter.stop()
    }

    @Test func fahrenheitAccountsReceiveFahrenheitWireSetpoints() async throws {
        let server = try HiveFixtureCloud()
        await server.setUserTemperatureUnit("F")
        await server.setProductPropsValue(productID: "heating-synthetic-1", key: "temperature", value: .number(68.9))
        await server.setProductStateValue(productID: "heating-synthetic-1", key: "target", value: .number(71.6))
        let (adapter, client, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let heating = try #require(devices.first { $0.nativeID == "heating-synthetic-1" })
        #expect(heating.state[.targetTemperatureCelsius]?.doubleValue == 22)

        _ = try await adapter.execute(.setThermostatSetpoint(celsius: 20), on: heating.id)
        let post = try #require(await client.requests().last { $0.method == .post && $0.url.path == "/1.0/nodes/heating/heating-synthetic-1" })
        let body = try JSONValue.decode(data: try #require(post.body))
        #expect(body.objectValue == ["target": .string("68")])
        await adapter.stop()
    }

    @Test func colorOnlyHSVCommandPreservesReportedValue() async throws {
        let server = try HiveFixtureCloud()
        await server.setProductStateValue(productID: "light-colour-synthetic-1", key: "value", value: .number(60))
        let (adapter, client, colourLight) = try await makeStartedColourLight(server: server)

        _ = try await adapter.execute(.setColorHSV(hue: 120, saturation: 80, brightness: nil), on: colourLight.id)

        let body = try await colourLightPostBody(client: client)
        expectExactHSVCommandBody(body, hue: 120, saturation: 80, value: "60")
        #expect(await server.productState(productID: "light-colour-synthetic-1", key: "value")?.stringValue == "60")
        await adapter.stop()
    }

    @Test func explicitHSVBrightnessIsSentAsWireValue() async throws {
        let server = try HiveFixtureCloud()
        await server.setProductStateValue(productID: "light-colour-synthetic-1", key: "value", value: .number(60))
        let (adapter, client, colourLight) = try await makeStartedColourLight(server: server)

        _ = try await adapter.execute(.setColorHSV(hue: 120, saturation: 80, brightness: 55), on: colourLight.id)

        let body = try await colourLightPostBody(client: client)
        expectExactHSVCommandBody(body, hue: 120, saturation: 80, value: "55")
        #expect(await server.productState(productID: "light-colour-synthetic-1", key: "value")?.stringValue == "55")
        await adapter.stop()
    }

    @Test func colorOnlyHSVCommandFallsBackToReportedBrightness() async throws {
        let server = try HiveFixtureCloud()
        await server.removeProductStateValue(productID: "light-colour-synthetic-1", key: "value")
        let (adapter, client, colourLight) = try await makeStartedColourLight(server: server)

        _ = try await adapter.execute(.setColorHSV(hue: 120, saturation: 80, brightness: nil), on: colourLight.id)

        let body = try await colourLightPostBody(client: client)
        expectExactHSVCommandBody(body, hue: 120, saturation: 80, value: "75")
        #expect(await server.productState(productID: "light-colour-synthetic-1", key: "value")?.stringValue == "75")
        await adapter.stop()
    }

    @Test func colorOnlyHSVCommandDefaultsWireValueTo100() async throws {
        let server = try HiveFixtureCloud()
        await server.removeProductStateValue(productID: "light-colour-synthetic-1", key: "value")
        await server.removeProductStateValue(productID: "light-colour-synthetic-1", key: "brightness")
        let (adapter, client, colourLight) = try await makeStartedColourLight(server: server)

        _ = try await adapter.execute(.setColorHSV(hue: 120, saturation: 80, brightness: nil), on: colourLight.id)

        let body = try await colourLightPostBody(client: client)
        expectExactHSVCommandBody(body, hue: 120, saturation: 80, value: "100")
        #expect(await server.productState(productID: "light-colour-synthetic-1", key: "value")?.stringValue == "100")
        await adapter.stop()
    }

    @Test func hotWaterLightAndPlugCommandsUseOnlyChangedFields() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, client, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        let hotWater = try #require(devices.first { $0.nativeID == "hotwater-synthetic-1" })
        let warmLight = try #require(devices.first { $0.nativeID == "light-warm-synthetic-1" })
        let colourLight = try #require(devices.first { $0.nativeID == "light-colour-synthetic-1" })
        let plug = try #require(devices.first { $0.nativeID == "plug-synthetic-1" })

        let prematureStop = try await adapter.execute(.stopHotWaterBoost, on: hotWater.id)
        #expect(prematureStop.status == .rejected)
        #expect(await server.writeCount == 0)

        _ = try await adapter.execute(.setHotWaterMode(.manual), on: hotWater.id)
        #expect(await server.productState(productID: "hotwater-synthetic-1", key: "mode")?.stringValue == "MANUAL")
        _ = try await adapter.execute(.startHotWaterBoost(minutes: 45), on: hotWater.id)
        #expect(await server.productState(productID: "hotwater-synthetic-1", key: "boost")?.stringValue == "45")
        _ = try await adapter.execute(.stopHotWaterBoost, on: hotWater.id)
        #expect(await server.productState(productID: "hotwater-synthetic-1", key: "mode")?.stringValue == "OFF")

        _ = try await adapter.execute(.setPower(false), on: warmLight.id)
        #expect(await server.productState(productID: "light-warm-synthetic-1", key: "status")?.stringValue == "OFF")
        _ = try await adapter.execute(.setBrightness(percent: 65), on: warmLight.id)
        #expect(await server.productState(productID: "light-warm-synthetic-1", key: "brightness")?.stringValue == "65")

        _ = try await adapter.execute(.setColorHSV(hue: 120, saturation: 80, brightness: 55), on: colourLight.id)
        #expect(await server.productState(productID: "light-colour-synthetic-1", key: "colourMode")?.stringValue == "COLOUR")
        #expect(await server.productState(productID: "light-colour-synthetic-1", key: "hue")?.stringValue == "120")
        _ = try await adapter.execute(.setColorTemperature(kelvin: 4000, brightness: nil), on: colourLight.id)
        #expect(await server.productState(productID: "light-colour-synthetic-1", key: "colourMode")?.stringValue == "WHITE")
        #expect(await server.productState(productID: "light-colour-synthetic-1", key: "colourTemperature")?.stringValue == "4000")
        await #expect(throws: CommandValidationError.self) {
            try await adapter.execute(.setColorTemperature(kelvin: 4000, brightness: 55), on: colourLight.id)
        }

        _ = try await adapter.execute(.setPower(true), on: plug.id)
        #expect(await server.productState(productID: "plug-synthetic-1", key: "status")?.stringValue == "ON")

        let posts = await client.requests().filter { $0.method == .post && $0.url.path.hasPrefix("/1.0/nodes/") }
        #expect(posts.count == 8)
        for post in posts {
            #expect(header(post, "content-type") == "application/json")
            #expect(header(post, "authorization") == "fixture-id-token")
        }
        await adapter.stop()
    }



    @Test func expiredRefreshTokenFallsBackToRememberedDeviceLoginBeforeWholeHomeFetch() async throws {
        let server = try HiveFixtureCloud()
        let fixedDate = Date(timeIntervalSince1970: 1_733_566_830)
        let (adapter, client, store) = try await makeAdapter(server: server, tokenCreatedAt: fixedDate.addingTimeInterval(-3300), cognitoHandler: { request in
            guard let bodyData = request.body, let body = try? JSONValue.decode(data: bodyData) else {
                return HTTPResponse(statusCode: 400, headers: [:], body: Data())
            }
            switch request.headers["x-amz-target"] {
            case "AWSCognitoIdentityProviderService.InitiateAuth":
                if body["AuthFlow"]?.stringValue == "REFRESH_TOKEN_AUTH" {
                    return HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"__type":"NotAuthorizedException","message":"Invalid Refresh Token"}"#.utf8))
                }
                #expect(body["AuthFlow"]?.stringValue == "USER_SRP_AUTH")
                #expect(body["AuthParameters"]?["DEVICE_KEY"] == nil)
                return try jsonResponse(.object([
                    "ChallengeName": .string("PASSWORD_VERIFIER"),
                    "ChallengeParameters": .object([
                        "USER_ID_FOR_SRP": .string("synthetic-user-001"),
                        "SALT": .string("aa801234567890ab"),
                        "SRP_B": .string("abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890"),
                        "SECRET_BLOCK": .string("c3ludGhldGljIHNlY3JldCBibG9jaw==")
                    ])
                ]))
            case "AWSCognitoIdentityProviderService.RespondToAuthChallenge":
                switch body["ChallengeName"]?.stringValue {
                case "PASSWORD_VERIFIER":
                    #expect(body["ChallengeResponses"]?["DEVICE_KEY"]?.stringValue == "fixture-device-key")
                    return try jsonResponse(.object([
                        "ChallengeName": .string("DEVICE_SRP_AUTH"),
                        "Session": .string("device-srp-session")
                    ]))
                case "DEVICE_SRP_AUTH":
                    #expect(body["ChallengeResponses"]?["DEVICE_KEY"]?.stringValue == "fixture-device-key")
                    return try jsonResponse(.object([
                        "ChallengeName": .string("DEVICE_PASSWORD_VERIFIER"),
                        "ChallengeParameters": .object([
                            "USERNAME": .string("synthetic-user-001"),
                            "SALT": .string("aa801234567890ab"),
                            "SRP_B": .string("abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890"),
                            "SECRET_BLOCK": .string("c3ludGhldGljIHNlY3JldCBibG9jaw==")
                        ])
                    ]))
                case "DEVICE_PASSWORD_VERIFIER":
                    #expect(body["ChallengeResponses"]?["DEVICE_KEY"]?.stringValue == "fixture-device-key")
                    #expect(body["ChallengeResponses"]?["PASSWORD_CLAIM_SIGNATURE"]?.stringValue == "i6Q0X6XBc/1U6YQnja636DKfxW674E0VrtF35LhLZAQ=")
                    return try jsonResponse(.object([
                        "AuthenticationResult": .object([
                            "AccessToken": .string("device-login-access"),
                            "IdToken": .string("device-login-id"),
                            "RefreshToken": .string("device-login-refresh"),
                            "ExpiresIn": .number(3600)
                        ])
                    ]))
                default:
                    return HTTPResponse(statusCode: 400, headers: [:], body: Data())
                }
            case "AWSCognitoIdentityProviderService.GetDevice":
                #expect(body["AccessToken"]?.stringValue == "fixture-access-token")
                #expect(body["DeviceKey"]?.stringValue == "fixture-device-key")
                return try jsonResponse(.object([
                    "Device": .object([
                        "DeviceAttributes": .array([
                            .object(["Name": .string("dev:device_remembered_status"), "Value": .string("remembered")])
                        ])
                    ])
                ]))
            default:
                return HTTPResponse(statusCode: 400, headers: [:], body: Data())
            }
        }, dateProvider: { fixedDate })

        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        #expect(devices.count == 6)
        let credentialKey: CredentialKey = .integration(.hive, account: "default", kind: "session")
        let persisted = try #require(try await store.value(for: credentialKey, as: HiveStoredSession.self))
        #expect(persisted.tokens.idToken == "device-login-id")
        #expect(persisted.tokens.refreshToken == "device-login-refresh")
        #expect(persisted.deviceCredentials?.deviceKey == "fixture-device-key")

        let targets = await client.requests().compactMap { $0.headers["x-amz-target"] }
        #expect(targets == [
            "AWSCognitoIdentityProviderService.InitiateAuth",
            "AWSCognitoIdentityProviderService.InitiateAuth",
            "AWSCognitoIdentityProviderService.RespondToAuthChallenge",
            "AWSCognitoIdentityProviderService.GetDevice",
            "AWSCognitoIdentityProviderService.RespondToAuthChallenge",
            "AWSCognitoIdentityProviderService.RespondToAuthChallenge"
        ])
        await adapter.stop()
    }

    @Test func interactiveSMSLoginRegistersDeviceAndPersistsSession() async throws {
        let counter = HiveTestRequestCounter()
        let client = ScriptedHTTPClient { request in
            let step = await counter.next()
            switch (step, request.headers["x-amz-target"]) {
            case (1, "AWSCognitoIdentityProviderService.InitiateAuth"):
                return try jsonResponse(.object([
                    "ChallengeName": .string("PASSWORD_VERIFIER"),
                    "ChallengeParameters": .object([
                        "USER_ID_FOR_SRP": .string("synthetic-user-001"),
                        "SALT": .string("aa801234567890ab"),
                        "SRP_B": .string("abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890"),
                        "SECRET_BLOCK": .string("c3ludGhldGljIHNlY3JldCBibG9jaw==")
                    ])
                ]))
            case (2, "AWSCognitoIdentityProviderService.RespondToAuthChallenge"):
                return try jsonResponse(.object([
                    "ChallengeName": .string("SMS_MFA"),
                    "Session": .string("synthetic-mfa-session")
                ]))
            case (3, "AWSCognitoIdentityProviderService.RespondToAuthChallenge"):
                return try jsonResponse(.object([
                    "AuthenticationResult": .object([
                        "AccessToken": .string("interactive-access"),
                        "IdToken": .string("interactive-id"),
                        "RefreshToken": .string("interactive-refresh"),
                        "ExpiresIn": .number(3600),
                        "NewDeviceMetadata": .object([
                            "DeviceGroupKey": .string("synthetic-group"),
                            "DeviceKey": .string("synthetic-device-key")
                        ])
                    ])
                ]))
            case (4, "AWSCognitoIdentityProviderService.ConfirmDevice"),
                 (5, "AWSCognitoIdentityProviderService.UpdateDeviceStatus"):
                return try jsonResponse(.object([:]))
            default:
                return HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"__type":"UnexpectedTestRequest","message":"unexpected request"}"#.utf8))
            }
        }
        let store = InMemoryCredentialStore()
        let instance = IntegrationInstance(id: "hive-interactive-test", kind: .hive, displayName: "Hive Interactive Test")
        let adapter = HiveAdapter(
            instance: instance,
            credentialStore: store,
            httpClient: client,
            configurationProvider: {
                HiveLoginConfiguration(poolID: "eu-west-1_synthetic", clientID: "fixture-client", region: "eu-west-1")
            },
            dateProvider: Date.init,
            sleep: { _ in },
            requestedSmallA: BigUInt("1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef", radix: 16),
            pollInterval: 120
        )

        let initial = try await adapter.beginAuthentication(.usernamePassword(username: "Fixture@Example.com", password: "correct fixture password"))
        guard case .needsOneTimeCode = initial else {
            Issue.record("Expected SMS continuation, got \(initial)")
            return
        }
        let final = try await adapter.continueAuthentication(.oneTimeCode("123456"))
        guard case .authenticated = final else {
            Issue.record("Expected authenticated continuation, got \(final)")
            return
        }

        let credentialKey: CredentialKey = .integration(.hive, account: "default", kind: "session")
        let persisted = try #require(try await store.value(for: credentialKey, as: HiveStoredSession.self))
        #expect(persisted.username == "fixture@example.com")
        #expect(persisted.password == "correct fixture password")
        #expect(persisted.tokens.idToken == "interactive-id")
        #expect(persisted.deviceCredentials?.deviceGroupKey == "synthetic-group")
        #expect(persisted.deviceCredentials?.deviceKey == "synthetic-device-key")
        #expect(persisted.deviceCredentials?.devicePassword.isEmpty == false)

        let recorded = await client.requests()
        #expect(recorded.count == 5)
        let sms = try JSONValue.decode(data: try #require(recorded[2].body))
        #expect(sms["ChallengeName"]?.stringValue == "SMS_MFA")
        #expect(sms["Session"]?.stringValue == "synthetic-mfa-session")
        #expect(sms["ChallengeResponses"]?["SMS_MFA_CODE"]?.stringValue == "123456")
        #expect(sms["ChallengeResponses"]?["USERNAME"]?.stringValue == "synthetic-user-001")
        #expect(recorded[3].headers["x-amz-target"] == "AWSCognitoIdentityProviderService.ConfirmDevice")
        #expect(recorded[4].headers["x-amz-target"] == "AWSCognitoIdentityProviderService.UpdateDeviceStatus")
    }


    /// Builds an adapter whose synthetic Cognito cloud walks
    /// InitiateAuth → PASSWORD_VERIFIER → SMS_MFA before reaching the caller's
    /// handler for the verification-code submission.
    private func makeSMSChallengeAdapter(
        codeHandler: @escaping @Sendable (HTTPRequest) async throws -> HTTPResponse
    ) -> (HiveAdapter, ScriptedHTTPClient) {
        let counter = HiveTestRequestCounter()
        let client = ScriptedHTTPClient { request in
            let step = await counter.next()
            switch (step, request.headers["x-amz-target"]) {
            case (1, "AWSCognitoIdentityProviderService.InitiateAuth"):
                return try jsonResponse(.object([
                    "ChallengeName": .string("PASSWORD_VERIFIER"),
                    "ChallengeParameters": .object([
                        "USER_ID_FOR_SRP": .string("synthetic-user-001"),
                        "SALT": .string("aa801234567890ab"),
                        "SRP_B": .string("abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef12345678901234567890"),
                        "SECRET_BLOCK": .string("c3ludGhldGljIHNlY3JldCBibG9jaw==")
                    ])
                ]))
            case (2, "AWSCognitoIdentityProviderService.RespondToAuthChallenge"):
                return try jsonResponse(.object([
                    "ChallengeName": .string("SMS_MFA"),
                    "Session": .string("synthetic-mfa-session")
                ]))
            default:
                return try await codeHandler(request)
            }
        }
        let adapter = HiveAdapter(
            instance: IntegrationInstance(id: "hive-clearing-test", kind: .hive, displayName: "Hive Clearing Test"),
            credentialStore: InMemoryCredentialStore(),
            httpClient: client,
            configurationProvider: {
                HiveLoginConfiguration(poolID: "eu-west-1_synthetic", clientID: "fixture-client", region: "eu-west-1")
            },
            dateProvider: Date.init,
            sleep: { _ in },
            requestedSmallA: BigUInt("1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef", radix: 16),
            pollInterval: 120
        )
        return (adapter, client)
    }

    @Test func failedVerificationCodeClearsPendingSecretsAndExpiresTheChallenge() async throws {
        let (adapter, client) = makeSMSChallengeAdapter { _ in
            HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"__type":"CodeMismatchException","message":"Invalid code"}"#.utf8))
        }

        let initial = try await adapter.beginAuthentication(.usernamePassword(username: "fixture@example.com", password: "synthetic-fixture-password"))
        guard case .needsOneTimeCode = initial else {
            Issue.record("Expected SMS continuation, got \(initial)")
            return
        }

        let wrong = try await adapter.continueAuthentication(.oneTimeCode("000000"))
        guard case .failed = wrong else {
            Issue.record("Expected the rejected code to fail, got \(wrong)")
            return
        }
        #expect(await adapter.healthSnapshot.state == .needsAuthentication)
        let requestsAfterFailure = await client.requests().count
        #expect(requestsAfterFailure == 3)

        // A terminal failure must drop the pending challenge, SRP material and
        // password: a late caller with the right code cannot continue the
        // abandoned attempt and triggers no network request.
        let late = try await adapter.continueAuthentication(.oneTimeCode("123456"))
        guard case .failed(let message) = late else {
            Issue.record("Expected the expired challenge to fail, got \(late)")
            return
        }
        #expect(message.contains("expired"))
        #expect(!message.contains("synthetic-fixture-password"))
        #expect(await client.requests().count == requestsAfterFailure)
    }

    @Test func cancelledAuthenticationClearsPendingSecretsAndExpiresTheChallenge() async throws {
        let (adapter, client) = makeSMSChallengeAdapter { _ in
            Issue.record("A cancelled challenge must not submit a verification code")
            return HTTPResponse(statusCode: 400, headers: [:], body: Data())
        }

        let initial = try await adapter.beginAuthentication(.usernamePassword(username: "fixture@example.com", password: "synthetic-fixture-password"))
        guard case .needsOneTimeCode = initial else {
            Issue.record("Expected SMS continuation, got \(initial)")
            return
        }
        #expect(await adapter.healthSnapshot.state == .authenticating)

        await adapter.cancelAuthentication()
        #expect(await adapter.healthSnapshot.state == .needsAuthentication)
        let cancelMessage = await adapter.healthSnapshot.message
        #expect(cancelMessage?.contains("cancelled") == true)
        let requestsAfterCancel = await client.requests().count
        #expect(requestsAfterCancel == 2)

        let late = try await adapter.continueAuthentication(.oneTimeCode("123456"))
        guard case .failed(let message) = late else {
            Issue.record("Expected the cancelled challenge to fail, got \(late)")
            return
        }
        #expect(message.contains("expired"))
        #expect(await client.requests().count == requestsAfterCancel)
    }

    @Test func operationalRefreshDoesNotMutatePendingReplacementSMSLogin() async throws {
        final class MutableDate: @unchecked Sendable {
            var date: Date
            init(_ date: Date) { self.date = date }
        }
        let server = try HiveFixtureCloud()
        let fixedDate = isoDate("2025-01-06T12:00:00Z")
        let mutableDate = MutableDate(fixedDate)
        let (adapter, _, store) = try await makeAdapter(server: server, tokenCreatedAt: fixedDate, cognitoHandler: { request in
            guard let data = request.body, let body = try? JSONValue.decode(data: data) else {
                return HTTPResponse(statusCode: 400, headers: [:], body: Data())
            }
            switch request.headers["x-amz-target"] {
            case "AWSCognitoIdentityProviderService.InitiateAuth":
                if body["AuthParameters"]?["REFRESH_TOKEN"] != nil {
                    return try jsonResponse(.object([
                        "AuthenticationResult": .object([
                            "AccessToken": .string("refreshed-access"),
                            "IdToken": .string("refreshed-id"),
                            "ExpiresIn": .number(3600)
                        ])
                    ]))
                }
                #expect(body["AuthParameters"]?["USERNAME"]?.stringValue == "replacement@example.com")
                return try jsonResponse(.object([
                    "ChallengeName": .string("PASSWORD_VERIFIER"),
                    "ChallengeParameters": .object([
                        "USER_ID_FOR_SRP": .string("replacement-user-001"),
                        "SALT": .string("aa801234567890ab"),
                        "SRP_B": .string("abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890"),
                        "SECRET_BLOCK": .string("c3ludGhldGljIHNlY3JldCBibG9jaw==")
                    ])
                ]))
            case "AWSCognitoIdentityProviderService.RespondToAuthChallenge":
                if body["ChallengeName"]?.stringValue == "PASSWORD_VERIFIER" {
                    return try jsonResponse(.object([
                        "ChallengeName": .string("SMS_MFA"),
                        "Session": .string("replacement-mfa-session")
                    ]))
                }
                #expect(body["ChallengeResponses"]?["USERNAME"]?.stringValue == "replacement-user-001")
                return try jsonResponse(.object([
                    "AuthenticationResult": .object([
                        "AccessToken": .string("replacement-access"),
                        "IdToken": .string("replacement-id"),
                        "RefreshToken": .string("replacement-refresh"),
                        "ExpiresIn": .number(3600),
                        "NewDeviceMetadata": .object([
                            "DeviceGroupKey": .string("replacement-group"),
                            "DeviceKey": .string("replacement-device-key")
                        ])
                    ])
                ]))
            case "AWSCognitoIdentityProviderService.ConfirmDevice", "AWSCognitoIdentityProviderService.UpdateDeviceStatus":
                return try jsonResponse(.object([:]))
            default:
                return HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"__type":"UnexpectedTestRequest","message":"unexpected request"}"#.utf8))
            }
        }, dateProvider: { mutableDate.date })

        try await adapter.start()
        let initial = try await adapter.beginAuthentication(.usernamePassword(username: "Replacement@Example.com", password: "replacement-password"))
        guard case .needsOneTimeCode = initial else {
            Issue.record("Expected SMS continuation, got \(initial)")
            return
        }

        mutableDate.date = mutableDate.date.addingTimeInterval(3300)
        try await adapter.refreshAll()
        let final = try await adapter.continueAuthentication(.oneTimeCode("123456"))
        guard case .authenticated = final else {
            Issue.record("Expected replacement login to authenticate, got \(final)")
            return
        }

        let credentialKey: CredentialKey = .integration(.hive, account: "default", kind: "session")
        let persisted = try #require(try await store.value(for: credentialKey, as: HiveStoredSession.self))
        #expect(persisted.username == "replacement@example.com")
        #expect(persisted.password == "replacement-password")
        #expect(persisted.tokens.idToken == "replacement-id")
    }

    @Test func staleFailedVerificationDoesNotInvalidateReplacementLogin() async throws {
        let wrongCodeStarted = HiveSMSRaceTracker()
        let client = ScriptedHTTPClient { request in
            switch request.headers["x-amz-target"] {
            case "AWSCognitoIdentityProviderService.InitiateAuth":
                return try jsonResponse(.object([
                    "ChallengeName": .string("PASSWORD_VERIFIER"),
                    "ChallengeParameters": .object([
                        "USER_ID_FOR_SRP": .string("synthetic-user-001"),
                        "SALT": .string("aa801234567890ab"),
                        "SRP_B": .string("abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890"),
                        "SECRET_BLOCK": .string("c3ludGhldGljIHNlY3JldCBibG9jaw==")
                    ])
                ]))
            case "AWSCognitoIdentityProviderService.RespondToAuthChallenge":
                guard let data = request.body, let body = try? JSONValue.decode(data: data) else {
                    return HTTPResponse(statusCode: 400, headers: [:], body: Data())
                }
                if body["ChallengeName"]?.stringValue == "PASSWORD_VERIFIER" {
                    return try jsonResponse(.object([
                        "ChallengeName": .string("SMS_MFA"),
                        "Session": .string("synthetic-mfa-session")
                    ]))
                }
                let code = body["ChallengeResponses"]?["SMS_MFA_CODE"]?.stringValue
                if code == "000000" {
                    await wrongCodeStarted.markStarted()
                    try await Task.sleep(nanoseconds: 100_000_000)
                    return HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"__type":"CodeMismatchException","message":"invalid code"}"#.utf8))
                }
                guard code == "123456" else {
                    return HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"__type":"CodeMismatchException","message":"unexpected code"}"#.utf8))
                }
                return try jsonResponse(.object([
                    "AuthenticationResult": .object([
                        "AccessToken": .string("replacement-access"),
                        "IdToken": .string("replacement-id"),
                        "RefreshToken": .string("replacement-refresh"),
                        "ExpiresIn": .number(3600),
                        "NewDeviceMetadata": .object([
                            "DeviceGroupKey": .string("synthetic-group"),
                            "DeviceKey": .string("synthetic-device-key")
                        ])
                    ])
                ]))
            case "AWSCognitoIdentityProviderService.ConfirmDevice", "AWSCognitoIdentityProviderService.UpdateDeviceStatus":
                return try jsonResponse(.object([:]))
            default:
                return HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"__type":"UnexpectedTestRequest","message":"unexpected request"}"#.utf8))
            }
        }
        let store = InMemoryCredentialStore()
        let instance = IntegrationInstance(id: "hive-stale-verification-test", kind: .hive, displayName: "Hive Stale Verification Test")
        let adapter = HiveAdapter(
            instance: instance,
            credentialStore: store,
            httpClient: client,
            configurationProvider: {
                HiveLoginConfiguration(poolID: "eu-west-1_synthetic", clientID: "fixture-client", region: "eu-west-1")
            },
            dateProvider: Date.init,
            sleep: { _ in },
            requestedSmallA: BigUInt("1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef", radix: 16),
            pollInterval: 120
        )

        let first = try await adapter.beginAuthentication(.usernamePassword(username: "fixture@example.com", password: "correct fixture password"))
        guard case .needsOneTimeCode = first else {
            Issue.record("Expected first SMS continuation, got \(first)")
            return
        }
        let staleAttempt = Task {
            try await adapter.continueAuthentication(.oneTimeCode("000000"))
        }
        for _ in 0..<30 {
            if await wrongCodeStarted.started { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }

        let replacement = try await adapter.beginAuthentication(.usernamePassword(username: "fixture@example.com", password: "correct fixture password"))
        guard case .needsOneTimeCode = replacement else {
            Issue.record("Expected replacement SMS continuation, got \(replacement)")
            return
        }
        _ = try? await staleAttempt.value

        let final = try await adapter.continueAuthentication(.oneTimeCode("123456"))
        guard case .authenticated = final else {
            Issue.record("Expected replacement login to authenticate, got \(final)")
            return
        }
    }

    @Test func signOutForgetsRememberedDeviceThenDeletesLocalSession() async throws {
        let server = try HiveFixtureCloud()
        let cognito = HiveTestRequestCounter()
        let (adapter, client, store) = try await makeAdapter(server: server) { request in
            _ = await cognito.next()
            #expect(request.headers["x-amz-target"] == "AWSCognitoIdentityProviderService.ForgetDevice")
            return try jsonResponse(.object([:]))
        }

        try await adapter.signOut()
        let recorded = await client.requests()
        #expect(recorded.count == 1)
        let forgetRequest = try #require(recorded.first)
        let body = try JSONValue.decode(data: try #require(forgetRequest.body))
        #expect(body["AccessToken"]?.stringValue == "fixture-access-token")
        #expect(body["DeviceKey"]?.stringValue == "fixture-device-key")
        let credentialKey: CredentialKey = .integration(.hive, account: "default", kind: "session")
        #expect(try await store.value(for: credentialKey, as: HiveStoredSession.self) == nil)
    }


    @Test func refreshEndpointFailureDoesNotFallBackToRememberedDeviceLogin() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, client, _) = try await makeAdapter(server: server, tokenCreatedAt: Date(timeIntervalSinceNow: -3300)) { _ in
            HTTPResponse(statusCode: 500, headers: [:], body: Data("synthetic cognito outage".utf8))
        }

        do {
            try await adapter.start()
            Issue.record("Expected the synthetic Cognito outage to fail startup")
        } catch let error as HiveError {
            guard case .api = error else {
                Issue.record("Expected an API error, got \(error)")
                return
            }
        }
        let cognitoRequests = await client.requests().filter { $0.headers["x-amz-target"] != nil }
        #expect(cognitoRequests.count == 1)
        #expect(cognitoRequests.first?.headers["x-amz-target"] == "AWSCognitoIdentityProviderService.InitiateAuth")
        #expect(await server.getAllCount == 0)
    }

    @Test func signOutDeletesLocalSessionEvenWhenForgetDeviceFails() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, client, store) = try await makeAdapter(server: server) { _ in
            HTTPResponse(statusCode: 500, headers: [:], body: Data("synthetic forget failure".utf8))
        }

        do {
            try await adapter.signOut()
            Issue.record("Expected remote sign-out failure to be reported")
        } catch {
        }
        #expect(await client.requests().count == 1)
        let credentialKey: CredentialKey = .integration(.hive, account: "default", kind: "session")
        #expect(try await store.value(for: credentialKey, as: HiveStoredSession.self) == nil)
    }

    @Test func expiredTokenIsRefreshedBeforeApiUseAndMissingRotationPreservesRefreshToken() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, client, store) = try await makeAdapter(server: server, tokenCreatedAt: Date(timeIntervalSinceNow: -3300)) { request in
            guard let data = request.body, let body = try? JSONValue.decode(data: data) else {
                return HTTPResponse(statusCode: 400, headers: [:], body: Data())
            }
            #expect(body["AuthFlow"]?.stringValue == "REFRESH_TOKEN_AUTH")
            #expect(body["AuthParameters"]?["REFRESH_TOKEN"]?.stringValue == "fixture-refresh-token")
            #expect(body["AuthParameters"]?["DEVICE_KEY"]?.stringValue == "fixture-device-key")
            return try jsonResponse(.object([
                "AuthenticationResult": .object([
                    "AccessToken": .string("rotated-access-token"),
                    "IdToken": .string("rotated-id-token"),
                    "ExpiresIn": .number(3600)
                ])
            ]))
        }

        try await adapter.start()
        _ = try await adapter.discoverDevices()
        let credentialKey: CredentialKey = .integration(.hive, account: "default", kind: "session")
        let persisted = try #require(try await store.value(for: credentialKey, as: HiveStoredSession.self))
        #expect(persisted.tokens.idToken == "rotated-id-token")
        #expect(persisted.tokens.refreshToken == "fixture-refresh-token")
        let apiRequests = await client.requests().filter { $0.url.path == "/1.0/nodes/all" }
        #expect(apiRequests.allSatisfy { header($0, "authorization") == "rotated-id-token" })
        await adapter.stop()
    }

    @Test func unchangedPollsAdvanceObservationTimeWithoutMovingLastChangedTime() async throws {
        final class MutableDate: @unchecked Sendable {
            var date = Date(timeIntervalSince1970: 1_750_000_000)
        }
        let mutableDate = MutableDate()
        let server = try HiveFixtureCloud()
        let (adapter, _, _) = try await makeAdapter(
            server: server,
            pollInterval: 0,
            dateProvider: { mutableDate.date }
        )
        let collector = HiveAdapterEventCollector()
        let stream = adapter.eventStream()
        let observation = Task {
            for await event in stream {
                await collector.append(event)
            }
        }

        try await adapter.start()
        let firstDevices = try await adapter.discoverDevices()
        let thermostatID = DeviceID(integrationID: "hive-test", nativeID: "thermostat-synthetic-1")
        let firstThermostat = try #require(firstDevices.first { $0.id == thermostatID })
        let untouchedID = try #require(firstDevices.first { $0.id != thermostatID }?.id)
        #expect(firstThermostat.state.observedAt == mutableDate.date)
        #expect(firstThermostat.state.updatedAt == mutableDate.date)

        // A later successful poll where nothing changed: the observation time
        // advances, but the last-changed time must stay where it was so the
        // tile keeps its real age instead of looking freshly updated.
        mutableDate.date = mutableDate.date.addingTimeInterval(120)
        let secondDevices = try await adapter.discoverDevices()
        let secondThermostat = try #require(secondDevices.first { $0.id == thermostatID })
        #expect(secondThermostat.state.observedAt == mutableDate.date)
        #expect(secondThermostat.state.updatedAt == firstThermostat.state.updatedAt)

        // A failed fetch marks cached devices stale; the next successful fetch
        // must still publish the full list so unchanged devices reconcile and
        // clear the stale flag rather than staying stuck.
        await server.setFailAllRequests(true)
        do {
            _ = try await adapter.discoverDevices()
            Issue.record("Expected the synthetic outage to fail refresh")
        } catch {}
        await server.setFailAllRequests(false)

        mutableDate.date = mutableDate.date.addingTimeInterval(120)
        let thirdDevices = try await adapter.discoverDevices()
        let thirdThermostat = try #require(thirdDevices.first { $0.id == thermostatID })
        #expect(thirdThermostat.state.observedAt == mutableDate.date)
        #expect(!thirdThermostat.state.isStale)
        #expect(thirdThermostat.state.updatedAt == firstThermostat.state.updatedAt)

        // A real value change is the only thing that moves `updatedAt`.
        await server.setDeviceOnline(deviceID: "thermostat-synthetic-1", online: false)
        mutableDate.date = mutableDate.date.addingTimeInterval(120)
        let fourthDevices = try await adapter.discoverDevices()
        let fourthThermostat = try #require(fourthDevices.first { $0.id == thermostatID })
        #expect(fourthThermostat.state.updatedAt == mutableDate.date)
        let untouched = try #require(fourthDevices.first { $0.id == untouchedID })
        #expect(untouched.state.updatedAt == firstThermostat.state.updatedAt)
        #expect(untouched.state.observedAt == mutableDate.date)

        // Every successful fetch publishes a full device list, including the
        // ones whose values did not change.
        var listCounts: [Int] = []
        for _ in 0..<50 {
            listCounts = await collector.events.compactMap { event in
                guard case .devicesChanged(let devices) = event else { return nil }
                return devices.count
            }
            if listCounts.count >= 4 { break }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(listCounts.count >= 4)
        #expect(listCounts.allSatisfy { $0 == firstDevices.count })

        observation.cancel()
        await adapter.stop()
    }
}

private func jsonResponse(_ value: JSONValue) throws -> HTTPResponse {
    HTTPResponse(statusCode: 200, headers: ["content-type": "application/json"], body: try value.encodedData())
}

private func header(_ request: HTTPRequest, _ name: String) -> String? {
    request.headers.first { $0.key.lowercased() == name.lowercased() }?.value
}
