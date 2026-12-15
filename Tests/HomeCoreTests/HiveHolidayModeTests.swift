import Foundation
import Testing
import BigInt
@testable import HomeCore

private func holidayJSONResponse(_ value: JSONValue) throws -> HTTPResponse {
    HTTPResponse(statusCode: 200, headers: [:], body: try value.encodedData())
}

private func holidayHeader(_ request: HTTPRequest, _ name: String) -> String? {
    request.headers.first { $0.key.lowercased() == name.lowercased() }?.value
}

struct HiveHolidayModeTests {
    private static let username = "hive-holiday-fixture@example.com"
    private static let password = "hive-holiday-fixture-password"
    private static let startMilliseconds = 1_783_006_500_000
    private static let endMilliseconds = 1_783_296_000_000
    private static let startsAt = Date(timeIntervalSince1970: 1_783_006_500)
    private static let endsAt = Date(timeIntervalSince1970: 1_783_296_000)

    private func makeAdapter(
        server: HiveFixtureCloud,
        cognitoHandler: (@Sendable (HTTPRequest) async throws -> HTTPResponse)? = nil,
        pollInterval: TimeInterval = 120,
        dateProvider: @escaping @Sendable () -> Date = Date.init
    ) async throws -> (HiveAdapter, ScriptedHTTPClient, InMemoryCredentialStore) {
        let client = ScriptedHTTPClient { request in
            if request.url.host == "cognito-idp.eu-west-1.amazonaws.com", let cognitoHandler {
                return try await cognitoHandler(request)
            }
            return try await server.handle(request)
        }
        let store = InMemoryCredentialStore()
        let session = HiveStoredSession(
            username: Self.username,
            password: Self.password,
            tokens: HiveTokenSet(idToken: "fixture-id-token", accessToken: "fixture-access-token", refreshToken: "fixture-refresh-token", expiresIn: 3600),
            deviceCredentials: HiveDeviceCredentials(deviceGroupKey: "eu-west-1_fixture", deviceKey: "fixture-device-key", devicePassword: "fixture-device-password")
        )
        try await store.setValue(session, for: .integration(.hive, account: "default", kind: "session"))
        let adapter = HiveAdapter(
            instance: IntegrationInstance(id: "hive-test", kind: .hive, displayName: "Hive Test"),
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

    private func holidayResponse(enabled: Bool, active: Bool, start: JSONValue? = nil, end: JSONValue? = nil, temperature: JSONValue? = nil) -> JSONValue {
        .object([
            "enabled": .bool(enabled),
            "active": .bool(active),
            "start": start ?? .null,
            "end": end ?? .null,
            "temperature": temperature ?? .null
        ])
    }

    @Test func valueModelKeepsActiveEnabledAndScheduledSemanticsAndValidatesInvariants() throws {
        let scheduled = try HiveHolidayMode.scheduled(startsAt: Self.startsAt, endsAt: Self.endsAt, temperatureCelsius: 12)
        #expect(scheduled.enabled)
        #expect(!scheduled.active)
        #expect(scheduled.status == .scheduled)

        let active = try HiveHolidayMode(enabled: true, active: true, startsAt: Self.startsAt, endsAt: Self.endsAt, temperatureCelsius: 12)
        #expect(active.status == .active)

        let off = try HiveHolidayMode(enabled: false, active: false)
        #expect(off.status == .off)
        #expect(off.startsAt == nil)
        #expect(off.temperatureCelsius == nil)

        let partial = try HiveHolidayMode(enabled: true, active: false)
        #expect(partial.status == .scheduled)
        #expect(partial.startsAt == nil)
        #expect(partial.endsAt == nil)
        #expect(partial.temperatureCelsius == nil)

        #expect(throws: HiveHolidayModeValidationError.endNotAfterStart) {
            _ = try HiveHolidayMode(enabled: true, active: false, startsAt: Self.endsAt, endsAt: Self.startsAt, temperatureCelsius: 12)
        }
        #expect(throws: HiveHolidayModeValidationError.invalidTemperature(4.9)) {
            _ = try HiveHolidayMode(enabled: true, active: false, startsAt: Self.startsAt, endsAt: Self.endsAt, temperatureCelsius: 4.9)
        }
        #expect(throws: HiveHolidayModeValidationError.invalidTemperature(32.1)) {
            _ = try HiveHolidayMode(enabled: true, active: false, startsAt: Self.startsAt, endsAt: Self.endsAt, temperatureCelsius: 32.1)
        }

        #expect(HiveHolidayModeCodec.epochMilliseconds(for: Date(timeIntervalSince1970: 1_783_767_707.701)) == 1_783_767_707_701)

        let roundTrip = try JSONDecoder().decode(HiveHolidayMode.self, from: JSONEncoder().encode(scheduled))
        #expect(roundTrip == scheduled)
    }

    @Test func codecDecodesScheduledActiveDisabledAndPartialStatesTruthfully() throws {
        let scheduledJSON = holidayResponse(
            enabled: true,
            active: false,
            start: .number(Double(Self.startMilliseconds)),
            end: .number(Double(Self.endMilliseconds)),
            temperature: .number(12)
        )
        var upstreamShapedObject = try #require(scheduledJSON.objectValue)
        upstreamShapedObject["status"] = .string("OK")
        let scheduled = try HiveHolidayModeCodec.decode(.object(upstreamShapedObject), temperatureUnit: "C")
        #expect(scheduled.status == .scheduled)
        #expect(scheduled.startsAt == Self.startsAt)
        #expect(scheduled.endsAt == Self.endsAt)
        #expect(scheduled.temperatureCelsius == 12)

        let activeJSON = holidayResponse(
            enabled: true,
            active: true,
            start: .number(Double(Self.startMilliseconds)),
            end: .number(Double(Self.endMilliseconds)),
            temperature: .number(12)
        )
        #expect(try HiveHolidayModeCodec.decode(activeJSON, temperatureUnit: "C").status == .active)

        // Do not invent an invariant that active implies enabled: Hive owns those
        // booleans, and active still wins for presentation if they are inconsistent.
        let activeWithoutEnabled = try HiveHolidayModeCodec.decode(holidayResponse(enabled: false, active: true), temperatureUnit: "C")
        #expect(activeWithoutEnabled.status == .active)
        #expect(!activeWithoutEnabled.enabled)
        #expect(activeWithoutEnabled.active)

        let disabledJSON = holidayResponse(enabled: false, active: false, temperature: .number(7))
        let disabled = try HiveHolidayModeCodec.decode(disabledJSON, temperatureUnit: "C")
        #expect(disabled.status == .off)
        #expect(disabled.startsAt == nil)
        #expect(disabled.temperatureCelsius == 7)

        let disabledResidualJSON = holidayResponse(
            enabled: false,
            active: false,
            start: .number(Double(Self.startMilliseconds)),
            end: .number(Double(Self.endMilliseconds)),
            temperature: .number(12)
        )
        let disabledResidual = try HiveHolidayModeCodec.decode(disabledResidualJSON, temperatureUnit: "C")
        #expect(disabledResidual.status == .off)
        #expect(disabledResidual.startsAt == Self.startsAt)
        #expect(disabledResidual.endsAt == Self.endsAt)

        let partialJSON = JSONValue.object([
            "enabled": .bool(true),
            "active": .bool(false)
        ])
        let partial = try HiveHolidayModeCodec.decode(partialJSON, temperatureUnit: "C")
        #expect(partial.status == .scheduled)
        #expect(partial.startsAt == nil)
        #expect(partial.endsAt == nil)
        #expect(partial.temperatureCelsius == nil)

        let fahrenheitJSON = holidayResponse(
            enabled: true,
            active: false,
            start: .number(Double(Self.startMilliseconds)),
            end: .number(Double(Self.endMilliseconds)),
            temperature: .number(53.6)
        )
        let fahrenheit = try HiveHolidayModeCodec.decode(fahrenheitJSON, temperatureUnit: "F")
        #expect(abs((fahrenheit.temperatureCelsius ?? 0) - 12) < 0.000001)
    }

    @Test func codecRejectsMalformedEmptyAndPhysicallyInvalidStates() throws {
        for malformed in [
            JSONValue.object([:]),
            .object(["enabled": .bool(true)]),
            .object(["enabled": .bool(true), "active": .string("false")]),
            .object(["enabled": .bool(true), "active": .bool(false), "start": .number(1.5)]),
            .object(["enabled": .bool(true), "active": .bool(false), "temperature": .string("12")])
        ] {
            #expect(throws: HiveError.self) {
                _ = try HiveHolidayModeCodec.decode(malformed, temperatureUnit: "C")
            }
        }

        let inverted = holidayResponse(
            enabled: true,
            active: false,
            start: .number(Double(Self.endMilliseconds)),
            end: .number(Double(Self.startMilliseconds)),
            temperature: .number(12)
        )
        #expect(throws: HiveHolidayModeValidationError.endNotAfterStart) {
            _ = try HiveHolidayModeCodec.decode(inverted, temperatureUnit: "C")
        }

        let invalidTemperature = holidayResponse(
            enabled: true,
            active: false,
            start: .number(Double(Self.startMilliseconds)),
            end: .number(Double(Self.endMilliseconds)),
            temperature: .number(40)
        )
        #expect(throws: HiveHolidayModeValidationError.invalidTemperature(40)) {
            _ = try HiveHolidayModeCodec.decode(invalidTemperature, temperatureUnit: "C")
        }
    }

    @Test func apiClientUsesExactHolidayMethodsPathsBodiesAndHeaders() async throws {
        let client = ScriptedHTTPClient { _ in
            HTTPResponse(statusCode: 200, headers: [:], body: Data("{}".utf8))
        }
        let api = HiveAPIClient(httpClient: client)
        _ = try await api.getHolidayMode(idToken: "fixture-id-token")
        _ = try await api.setHolidayMode(idToken: "fixture-id-token", startMilliseconds: Self.startMilliseconds, endMilliseconds: Self.endMilliseconds, temperature: 12.5)
        _ = try await api.cancelHolidayMode(idToken: "fixture-id-token")

        let requests = await client.requests()
        #expect(requests.count == 3)
        #expect(requests[0].method == .get)
        #expect(requests[0].url.path == "/1.0/holiday-mode")
        #expect(requests[0].body == nil)

        #expect(requests[1].method == .post)
        #expect(requests[1].url.path == "/1.0/holiday-mode")
        let postBody = try JSONValue.decode(data: try #require(requests[1].body))
        #expect(postBody.objectValue == [
            "start": .number(Double(Self.startMilliseconds)),
            "end": .number(Double(Self.endMilliseconds)),
            "temperature": .number(12.5)
        ])

        #expect(requests[2].method == .delete)
        #expect(requests[2].url.path == "/1.0/holiday-mode")
        let deleteBody = try JSONValue.decode(data: try #require(requests[2].body))
        #expect(deleteBody.objectValue == [:])

        for request in requests {
            #expect(holidayHeader(request, "authorization") == "fixture-id-token")
            #expect(holidayHeader(request, "authorization")?.hasPrefix("Bearer") == false)
            #expect(holidayHeader(request, "content-type") == "application/json")
            #expect(holidayHeader(request, "accept") == "*/*")
            #expect(holidayHeader(request, "user-agent") == "Hive/12.04.0 iOS/18.3.1 Apple")
            #expect(request.timeoutInterval == 5)
        }
    }

    @Test func apiClientPreservesNearEmptySetWriteResponses() async throws {
        let client = ScriptedHTTPClient { _ in
            HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"set":true}"#.utf8))
        }
        let api = HiveAPIClient(httpClient: client)
        let postResponse = try await api.setHolidayMode(idToken: "fixture-id-token", startMilliseconds: Self.startMilliseconds, endMilliseconds: Self.endMilliseconds, temperature: 12)
        let deleteResponse = try await api.cancelHolidayMode(idToken: "fixture-id-token")
        #expect(postResponse.objectValue == ["set": .bool(true)])
        #expect(deleteResponse.objectValue == ["set": .bool(true)])
    }

    @Test func apiClientAcceptsEmptyWriteResponsesButRejectsEmptyReadJSON() async throws {
        let empty204 = ScriptedHTTPClient { _ in
            HTTPResponse(statusCode: 204, headers: [:], body: Data())
        }
        let api204 = HiveAPIClient(httpClient: empty204)
        _ = try await api204.setHolidayMode(idToken: "fixture-id-token", startMilliseconds: Self.startMilliseconds, endMilliseconds: Self.endMilliseconds, temperature: 12)
        _ = try await api204.cancelHolidayMode(idToken: "fixture-id-token")

        let whitespace200 = ScriptedHTTPClient { _ in
            HTTPResponse(statusCode: 200, headers: [:], body: Data(" \n".utf8))
        }
        let api200 = HiveAPIClient(httpClient: whitespace200)
        _ = try await api200.setHolidayMode(idToken: "fixture-id-token", startMilliseconds: Self.startMilliseconds, endMilliseconds: Self.endMilliseconds, temperature: 12)

        do {
            _ = try await api200.getHolidayMode(idToken: "fixture-id-token")
            Issue.record("Expected an empty holiday-mode GET body to be invalid")
        } catch let error as HiveError {
            guard case .invalidResponse = error else {
                Issue.record("Expected invalid-response error, got \(error)")
                return
            }
        }
    }

    @Test func adapterReadsHolidayModeWithoutInventingMissingFields() async throws {
        let server = try HiveFixtureCloud()
        await server.replaceHolidayModeResponse(.object([
            "enabled": .bool(true),
            "active": .bool(true)
        ]))
        let (adapter, client, _) = try await makeAdapter(server: server)
        try await adapter.start()

        let mode = try await adapter.holidayMode()

        #expect(mode.status == .active)
        #expect(mode.enabled)
        #expect(mode.active)
        #expect(mode.startsAt == nil)
        #expect(mode.endsAt == nil)
        #expect(mode.temperatureCelsius == nil)
        let requests = await client.requests()
        let read = try #require(requests.last { $0.method == .get && $0.url.path == "/1.0/holiday-mode" })
        #expect(holidayHeader(read, "authorization") == "fixture-id-token")
        await adapter.stop()
    }

    @Test func adapterRejectsEmptyHolidayModeReadInsteadOfClaimingOff() async throws {
        let server = try HiveFixtureCloud()
        await server.replaceHolidayModeResponse(.object([:]))
        let (adapter, _, _) = try await makeAdapter(server: server)
        try await adapter.start()

        do {
            _ = try await adapter.holidayMode()
            Issue.record("Expected malformed empty holiday-mode state to throw")
        } catch let error as HiveError {
            guard case .invalidResponse = error else {
                Issue.record("Expected invalid-response error, got \(error)")
                return
            }
        }
        await adapter.stop()
    }

    @Test func scheduleHolidayModePostsEpochMillisecondsForcesWholeHomeRefreshAndVerifies() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, client, _) = try await makeAdapter(server: server)
        try await adapter.start()
        #expect(await server.getAllCount == 1)

        try await adapter.scheduleHolidayMode(startsAt: Self.startsAt, endsAt: Self.endsAt, temperatureCelsius: 12.5)

        #expect(await server.holidayWriteCount == 1)
        #expect(await server.holidayGetCount == 1)
        #expect(await server.getAllCount == 2)
        let requests = await client.requests()
        let write = try #require(requests.last { $0.method == .post && $0.url.path == "/1.0/holiday-mode" })
        let body = try JSONValue.decode(data: try #require(write.body))
        #expect(body.objectValue == [
            "start": .number(Double(Self.startMilliseconds)),
            "end": .number(Double(Self.endMilliseconds)),
            "temperature": .number(12.5)
        ])
        #expect(holidayHeader(write, "authorization") == "fixture-id-token")
        #expect(holidayHeader(write, "content-type") == "application/json")
        let verificationReadIndex = requests.lastIndex { $0.method == .get && $0.url.path == "/1.0/holiday-mode" }
        let writeIndex = requests.lastIndex { $0.method == .post && $0.url.path == "/1.0/holiday-mode" }
        #expect(writeIndex != nil)
        #expect(verificationReadIndex != nil)
        if let writeIndex, let verificationReadIndex {
            #expect(writeIndex < verificationReadIndex)
        }
        await adapter.stop()
    }

    @Test func holidayReadBeforeStartLoadsAccountUnitBeforeConversion() async throws {
        let server = try HiveFixtureCloud()
        await server.setUserTemperatureUnit("F")
        await server.replaceHolidayModeResponse(holidayResponse(
            enabled: true,
            active: false,
            start: .number(Double(Self.startMilliseconds)),
            end: .number(Double(Self.endMilliseconds)),
            temperature: .number(53.6)
        ))
        let (adapter, _, _) = try await makeAdapter(server: server)

        let mode = try await adapter.holidayMode()

        #expect(abs((mode.temperatureCelsius ?? 0) - 12) < 0.000001)
        #expect(await server.getAllCount == 1)
        #expect(await server.holidayGetCount == 1)
    }

    @Test func fahrenheitHolidayModeConvertsOnlyAtTheWireBoundary() async throws {
        let server = try HiveFixtureCloud()
        await server.setUserTemperatureUnit("F")
        await server.replaceHolidayModeResponse(holidayResponse(
            enabled: true,
            active: false,
            start: .number(Double(Self.startMilliseconds)),
            end: .number(Double(Self.endMilliseconds)),
            temperature: .number(53.6)
        ))
        let (adapter, client, _) = try await makeAdapter(server: server)
        try await adapter.start()

        let initial = try await adapter.holidayMode()
        #expect(abs((initial.temperatureCelsius ?? 0) - 12) < 0.000001)

        try await adapter.scheduleHolidayMode(startsAt: Self.startsAt, endsAt: Self.endsAt, temperatureCelsius: 12)
        let requests = await client.requests()
        let write = try #require(requests.last { $0.method == .post && $0.url.path == "/1.0/holiday-mode" })
        let body = try JSONValue.decode(data: try #require(write.body))
        #expect(body["temperature"]?.doubleValue == 53.6)
        await adapter.stop()
    }

    @Test func scheduleValidationRejectsBadWindowAndTemperatureBeforeNetwork() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, _, _) = try await makeAdapter(server: server)
        try await adapter.start()
        let initialWrites = await server.holidayWriteCount

        do {
            try await adapter.scheduleHolidayMode(startsAt: Self.endsAt, endsAt: Self.startsAt, temperatureCelsius: 12)
            Issue.record("Expected inverted holiday window rejection")
        } catch let error as HiveHolidayModeValidationError {
            #expect(error == .endNotAfterStart)
        }
        do {
            try await adapter.scheduleHolidayMode(startsAt: Self.startsAt, endsAt: Self.endsAt, temperatureCelsius: 40)
            Issue.record("Expected out-of-range holiday temperature rejection")
        } catch let error as HiveHolidayModeValidationError {
            #expect(error == .invalidTemperature(40))
        }
        #expect(await server.holidayWriteCount == initialWrites)
        await adapter.stop()
    }

    @Test func scheduleWriteFailsWhenHiveAcceptsButVerificationDoesNotMatch() async throws {
        let server = try HiveFixtureCloud()
        await server.setDropHolidayWrites(true)
        let (adapter, _, _) = try await makeAdapter(server: server)
        try await adapter.start()

        do {
            try await adapter.scheduleHolidayMode(startsAt: Self.startsAt, endsAt: Self.endsAt, temperatureCelsius: 12)
            Issue.record("Expected holiday-mode verification failure")
        } catch let error as HiveError {
            #expect(String(describing: error).contains("verification did not match"))
        }
        #expect(await server.holidayWriteCount == 1)
        #expect(await server.holidayGetCount == 1)
        #expect(await server.getAllCount == 2)
        await adapter.stop()
    }

    @Test func cancelHolidayModeSendsEmptyJSONDeleteForcesRefreshAndVerifiesOff() async throws {
        let server = try HiveFixtureCloud()
        await server.replaceHolidayModeResponse(holidayResponse(
            enabled: true,
            active: false,
            start: .number(Double(Self.startMilliseconds)),
            end: .number(Double(Self.endMilliseconds)),
            temperature: .number(12)
        ))
        let (adapter, client, _) = try await makeAdapter(server: server)
        try await adapter.start()
        #expect(await server.getAllCount == 1)

        try await adapter.cancelHolidayMode()

        #expect(await server.holidayDeleteCount == 1)
        #expect(await server.holidayGetCount == 1)
        #expect(await server.getAllCount == 2)
        let requests = await client.requests()
        let delete = try #require(requests.last { $0.method == .delete && $0.url.path == "/1.0/holiday-mode" })
        let body = try JSONValue.decode(data: try #require(delete.body))
        #expect(body.objectValue == [:])
        #expect(holidayHeader(delete, "authorization") == "fixture-id-token")
        await adapter.stop()
    }

    @Test func cancelFailsWhenVerificationStillShowsScheduledHoliday() async throws {
        let server = try HiveFixtureCloud()
        await server.replaceHolidayModeResponse(holidayResponse(
            enabled: true,
            active: false,
            start: .number(Double(Self.startMilliseconds)),
            end: .number(Double(Self.endMilliseconds)),
            temperature: .number(12)
        ))
        await server.setDropHolidayWrites(true)
        let (adapter, _, _) = try await makeAdapter(server: server)
        try await adapter.start()

        do {
            try await adapter.cancelHolidayMode()
            Issue.record("Expected cancellation verification failure")
        } catch let error as HiveError {
            #expect(String(describing: error).contains("cancellation but verification did not match"))
        }
        #expect(await server.holidayDeleteCount == 1)
        await adapter.stop()
    }

    @Test func unauthorizedHolidayWriteReauthenticatesAndRetriesWithFreshToken() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, client, _) = try await makeAdapter(server: server, cognitoHandler: { request in
            #expect(request.headers["x-amz-target"] == "AWSCognitoIdentityProviderService.InitiateAuth")
            return try holidayJSONResponse(.object([
                "AuthenticationResult": .object([
                    "AccessToken": .string("relogin-access-token"),
                    "IdToken": .string("relogin-id-token"),
                    "RefreshToken": .string("relogin-refresh-token"),
                    "ExpiresIn": .number(3600)
                ])
            ]))
        })
        try await adapter.start()
        await server.setUnauthorizedNextHolidayRequest()

        try await adapter.scheduleHolidayMode(startsAt: Self.startsAt, endsAt: Self.endsAt, temperatureCelsius: 12)

        let requests = await client.requests()
        let writes = requests.filter { $0.method == .post && $0.url.path == "/1.0/holiday-mode" }
        #expect(writes.count == 2)
        #expect(holidayHeader(try #require(writes.first), "authorization") == "fixture-id-token")
        #expect(holidayHeader(try #require(writes.last), "authorization") == "relogin-id-token")
        #expect(await server.holidayWriteCount == 1)
        await adapter.stop()
    }

    @Test func rejectedReauthenticationDuringHolidayWriteSuspendsPolling() async throws {
        let server = try HiveFixtureCloud()
        let (adapter, _, _) = try await makeAdapter(server: server, cognitoHandler: { _ in
            HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"__type":"NotAuthorizedException","message":"incorrect username or password"}"#.utf8))
        })
        try await adapter.start()
        #expect(await adapter.isPollingActive)
        await server.setUnauthorizedNextHolidayRequest()

        do {
            try await adapter.scheduleHolidayMode(startsAt: Self.startsAt, endsAt: Self.endsAt, temperatureCelsius: 12)
            Issue.record("Expected reauthentication failure")
        } catch let error as HiveError {
            #expect(error == .reauthenticationRequired)
        }
        #expect(await adapter.healthSnapshot.state == .needsAuthentication)
        #expect(await adapter.isPollingActive == false)
        await adapter.stop()
    }
}
