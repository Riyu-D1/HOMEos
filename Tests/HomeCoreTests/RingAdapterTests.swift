import Foundation
import Testing
@testable import HomeCore

struct RingAdapterTests {
    /// Synthetic fixture shaped from the field values (not identifiers) of the
    /// owner's read-only `ring_devices` response on 2026-12-17: two battery
    /// Stick Up Cams that Ring reports online, one with an empty battery and
    /// one with motion detection off. Neither may be shown as offline.
    @Test func onlineBatteryCamerasExplainMissingMediaInsteadOfLookingOffline() throws {
        let response = try JSONValue.decode(string: """
        {"doorbots":[{"id":1001,"description":"Fixture Doorbell","kind":"cocoa_doorbell","alerts":{"connection":"online"},
          "settings":{"motion_detection_enabled":true},"battery_life":"69","external_connection":false,"health":{"battery_percentage":69}}],
         "stickup_cams":[
          {"id":1002,"description":"Fixture Cam Empty","kind":"cocoa_camera_v2","alerts":{"connection":"online","battery":"lowest"},
           "settings":{"power_mode":"battery","motion_detection_enabled":true},"battery_life":"0","external_connection":false,"health":{"battery_percentage":0}},
          {"id":1003,"description":"Fixture Cam Motion Off","kind":"cocoa_camera_v2","alerts":{"connection":"online"},
           "settings":{"power_mode":"battery","motion_detection_enabled":false},"battery_life":"95","external_connection":false,"health":{"battery_percentage":95}}]}
        """)
        let devices = Dictionary(uniqueKeysWithValues: RingDeviceMapper.devices(from: response, integrationID: "ring.test").map { ($0.nativeID, $0) })
        for id in ["1001", "1002", "1003"] {
            let device = try #require(devices[id])
            #expect(device.connectivity == .online)
            #expect(device.state.isReachable)
        }
        #expect(devices["1002"]?.metadata["ring.batteryAlert"] == "lowest")
        #expect(devices["1002"]?.state[.batteryPercent]?.intValue == 0)
        #expect(devices["1003"]?.metadata["ring.snapshotsBlocked"] == "true")
        guard case .camera(let blocked)? = devices["1003"]?.capability(.camera) else { Issue.record("camera"); return }
        #expect(blocked.supportsSnapshot == false)
        guard case .camera(let normal)? = devices["1001"]?.capability(.camera) else { Issue.record("camera"); return }
        #expect(normal.supportsSnapshot)
        #expect(devices["1001"]?.metadata["ring.batteryAlert"] == nil)
    }

    @Test func syntheticRingDevicesMapEvidenceBackedCapabilitiesAndState() async throws {
        let response = try loadRingDevicesFixture()
        let mapped = RingDeviceMapper.devices(from: response, integrationID: "ring.test")
        #expect(mapped.count == 2)

        let doorbell = try #require(mapped.first { $0.name == "Front Door" })
        #expect(doorbell.id == DeviceID(integrationID: "ring.test", nativeID: "48291001"))
        #expect(doorbell.supports(.camera))
        #expect(doorbell.supports(.motionEvents))
        #expect(doorbell.supports(.dingEvents))
        #expect(doorbell.supports(.battery))
        #expect(doorbell.supports(.cameraLight))
        #expect(doorbell.supports(.siren))
        #expect(doorbell.state[.batteryPercent]?.intValue == 87)
        #expect(doorbell.state[.signalStrength]?.intValue == -54)
        #expect(doorbell.state[.cameraLightOn]?.boolValue == false)
        #expect(doorbell.state[.sirenActive]?.boolValue == false)
        #expect(doorbell.connectivity == .online)
        if case .camera(let camera) = try #require(doorbell.capability(.camera)) {
            #expect(camera.supportsSnapshot)
            #expect(!camera.supportsLiveStream)
            #expect(camera.supportsRecordingHistory)
        } else {
            Issue.record("Expected camera capability")
        }

        let garden = try #require(mapped.first { $0.name == "Garden" })
        #expect(garden.connectivity == .offline)
        #expect(!garden.supports(.dingEvents))
        #expect(garden.supports(.motionEvents))
        #expect(!garden.supports(.battery))
        #expect(garden.metadata["ring.edgeLocalStorage"] == "true")
        #expect(garden.metadata["ring.recordingSubscriptionInactive"] == "true")
        #expect(garden.metadata["ring.videoEndToEndEncryption"] == "true")
        #expect(garden.metadata["ring.connection"] == "offline")
        #expect(doorbell.metadata["ring.connection"] == "online")
        #expect(doorbell.metadata["ring.videoEndToEndEncryption"] == nil)
    }

    @Test func explicitShowRecordingsFalseIsAuthoritativeOverLegacySubscriptionFields() {
        func response(features: JSONValue) -> JSONValue {
            .object([
                "stickup_cams": .array([
                    .object([
                        "id": .number(48291003),
                        "description": .string("Recording Flag Test"),
                        "kind": .string("stickup_cam_v4"),
                        "features": features,
                        "subscribed": .bool(true),
                        "settings": .object(["enable_vod": .bool(true)])
                    ])
                ])
            ])
        }

        let explicitFalse = RingDeviceMapper.devices(
            from: response(features: .object(["show_recordings": .bool(false)])),
            integrationID: "ring.test"
        )
        let missingFlag = RingDeviceMapper.devices(
            from: response(features: .object([:])),
            integrationID: "ring.test"
        )

        if case .camera(let capability) = explicitFalse[0].capability(.camera) {
            #expect(!capability.supportsRecordingHistory)
        } else {
            Issue.record("Expected camera capability")
        }
        if case .camera(let capability) = missingFlag[0].capability(.camera) {
            #expect(!capability.supportsRecordingHistory)
        } else {
            Issue.record("Expected camera capability")
        }
    }

    @Test func passwordLoginUsesRingOAuthShapeAndPersistsNoPassword() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        let adapter = makeAdapter(http: http, store: store)
        let result = try await adapter.beginAuthentication(.usernamePassword(username: "fixture@example.invalid", password: "synthetic-password"))
        #expect(result.isAuthenticated)

        let requests = await http.requests()
        let oauth = try #require(requests.first { $0.url.host == "oauth.ring.com" })
        #expect(oauth.method == .post)
        #expect(oauth.headers["2fa-support"] == "true")
        #expect(oauth.headers["hardware_id"]?.isEmpty == false)
        #expect(oauth.headers["User-Agent"] == "android:com.ringapp")
        let body = try #require(oauth.body)
        let json = formFields(body)
        #expect(json["client_id"] == "ring_official_android")
        #expect(json["scope"] == "client")
        #expect(json["grant_type"] == "password")
        #expect(json["username"] == "fixture@example.invalid")
        #expect(oauth.headers["content-type"] == "application/x-www-form-urlencoded;charset=UTF-8")
        #expect(oauth.headers["authorization"] == "Basic " + Data("ring_official_android:".utf8).base64EncodedString())

        let stored = try await store.value(for: CredentialKey(rawValue: "homeos.ring.ring.test.session"), as: RingStoredSession.self)
        #expect(stored?.tokens.refreshToken == "fixture-refresh-1")
        let rawSecret = try #require(await store.secret(for: CredentialKey(rawValue: "homeos.ring.ring.test.session")))
        #expect(!String(decoding: rawSecret, as: UTF8.self).contains("synthetic-password"))
    }

    @Test func invalidPasswordMapsToInvalidCredentials() async throws {
        let http = ScriptedHTTPClient { _ in
            HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"error":"invalid_grant"}"#.utf8))
        }
        let client = RingAPIClient(httpClient: http)
        do {
            _ = try await client.passwordLogin(username: "fixture@example.invalid", password: "bad-password", hardwareID: "fixture-hardware")
            Issue.record("Expected invalid-password login to fail")
        } catch let error as RingError {
            #expect(error == .invalidUsernameOrPassword)
        }
    }

    @Test func passwordLoginCanRequireAndContinueWithOneTimeCode() async throws {
        let cloud = RingFixtureCloud(require2FA: true)
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        let adapter = makeAdapter(http: http, store: store)
        let first = try await adapter.beginAuthentication(.usernamePassword(username: "fixture@example.invalid", password: "synthetic-password"))
        guard case .needsOneTimeCode(let prompt) = first else {
            Issue.record("Expected 2FA continuation, got \(first)")
            return
        }
        #expect(prompt.contains("sms") || prompt.contains("text/email"))
        // The challenge response carries the account phone number; the prompt
        // shown in HOMEos must never echo it.
        #expect(!prompt.contains("+44"))
        #expect(!prompt.contains("0000"))

        let wrong = try await adapter.continueAuthentication(.oneTimeCode("000000"))
        guard case .needsOneTimeCode = wrong else {
            Issue.record("Expected invalid-code retry continuation, got \(wrong)")
            return
        }
        let second = try await adapter.continueAuthentication(.oneTimeCode("123456"))
        #expect(second.isAuthenticated)
        let requests = await http.requests()
        let oauthRequests = requests.filter { $0.url.host == "oauth.ring.com" }
        #expect(oauthRequests.count == 3)
        #expect(oauthRequests[1].headers["2fa-code"] == "000000")
        #expect(oauthRequests[2].headers["2fa-code"] == "123456")
    }

    @Test func startCreatesSessionFetchesDevicesAndUsesBearerHeaders() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        #expect(devices.count == 2)

        let requests = await http.requests()
        let session = try #require(requests.first { $0.url.path == "/clients_api/session" })
        #expect(session.method == .post)
        #expect(session.headers["authorization"] == "Bearer fixture-access")
        let sessionBody = try #require(session.body)
        let sessionJSON = try JSONValue.decode(data: sessionBody)
        #expect(sessionJSON["device"]?["hardware_id"]?.stringValue == "fixture-hardware")
        #expect(sessionJSON["device"]?["metadata"]?["api_version"]?.stringValue == "11")

        let devicesRequest = try #require(requests.first { $0.url.path == "/clients_api/ring_devices" })
        #expect(devicesRequest.headers["authorization"] == "Bearer fixture-access")
        #expect(devicesRequest.headers["hardware_id"] == "fixture-hardware")
    }


    @Test func startupRateLimitPreservesRetryAfterInOfflineHealth() async throws {
        let cloud = RingFixtureCloud()
        await cloud.setRateLimitAllRequests(true)
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)

        do {
            try await adapter.start()
            Issue.record("Ring start unexpectedly succeeded while rate limited")
        } catch {}
        let health = await adapter.healthSnapshot
        #expect(health.state == .offline)
        let remainingRetryDelay = try #require(health.retryAt?.timeIntervalSinceNow)
        #expect(remainingRetryDelay > 60)
        #expect(remainingRetryDelay <= 120)
    }

    @Test func pollingPublishesOfflineRetryAndRecoveredNativeHealth() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        let healthStream = adapter.healthStream()
        try await adapter.start()
        // A healthy inventory/history poll is healthy, not degraded: live view
        // availability must never mark polling as broken.
        let initial = await nextHealth(from: healthStream, state: .ready)
        #expect(initial?.message == nil)

        await cloud.setFailAllRequests(true)
        let retryDelay = await adapter.pollTick()
        #expect(retryDelay == 30)
        let offline = await nextHealth(from: healthStream, state: .offline)
        #expect(offline?.retryAt != nil)

        await cloud.setFailAllRequests(false)
        let recoveredDelay = await adapter.pollTick()
        #expect(recoveredDelay == 3600)
        let recovered = await nextHealth(from: healthStream, state: .ready)
        #expect(recovered?.message == nil)
        await adapter.stop()
    }


    @Test func authenticationFailureSuspendsRingPolling() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        try await adapter.start()
        #expect(await adapter.isPollingActive)

        await cloud.setUnauthorizedAllRequests(true)
        _ = await adapter.pollTick()
        #expect(await adapter.healthSnapshot.state == .needsAuthentication)
        #expect(await adapter.isPollingActive == false)
        await adapter.stop()
    }

    @Test func cancelledReplacementVerificationDoesNotSuspendWorkingRingPolling() async throws {
        let cloud = RingFixtureCloud(require2FA: true)
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        try await adapter.start()
        #expect(await adapter.isPollingActive)

        let continuation = try await adapter.beginAuthentication(.usernamePassword(username: "fixture@example.invalid", password: "replacement-password"))
        guard case .needsOneTimeCode = continuation else {
            Issue.record("Expected Ring verification continuation, got \(continuation)")
            return
        }
        await adapter.cancelAuthentication()
        #expect(await adapter.healthSnapshot.state == .needsAuthentication)
        #expect(await adapter.isPollingActive)
        await adapter.stop()
    }

    @Test func startupAuthenticationFailureDoesNotStartRingPolling() async throws {
        let cloud = RingFixtureCloud()
        await cloud.setUnauthorizedEventHistory(true)
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)

        try await adapter.start()
        #expect(await adapter.healthSnapshot.state == .needsAuthentication)
        #expect(await adapter.isPollingActive == false)
        await adapter.stop()
    }

    @Test func pollingReportsEventHistoryFailureSeparatelyFromDeviceRefreshFailure() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        let healthStream = adapter.healthStream()
        try await adapter.start()
        _ = await nextHealth(from: healthStream, state: .ready)

        await cloud.setFailEventHistory(true)
        let retryDelay = await adapter.pollTick()
        #expect(retryDelay == 30)
        let historyFailure = await nextHealth(from: healthStream, state: .degraded)
        #expect(historyFailure?.message?.contains("Ring event history is unavailable") == true)
        #expect(historyFailure?.message?.contains("live view") == false)
        #expect(historyFailure?.retryAt != nil)
        #expect(historyFailure?.affectedCapabilities == [.motionEvents, .dingEvents])

        await cloud.setFailEventHistory(false)
        _ = await adapter.pollTick()
        let recovered = await nextHealth(from: healthStream, state: .ready)
        #expect(recovered?.message == nil)
        await adapter.stop()
    }


    @Test func pollingHonoursRingHistoryRateLimitRetryAfter() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        let healthStream = adapter.healthStream()
        try await adapter.start()
        _ = await nextHealth(from: healthStream, state: .ready)

        await cloud.setRateLimitEventHistory(true)
        let retryDelay = await adapter.pollTick()
        #expect(retryDelay == 90)
        let rateLimited = await nextHealth(from: healthStream, state: .degraded)
        #expect(rateLimited?.retryAt != nil)
        #expect(rateLimited?.message?.contains("Ring event history is unavailable") == true)
        await adapter.stop()
    }


    @Test func pollingUsesLatestRateLimitAcrossMixedHistoryFailures() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        try await adapter.start()
        await cloud.setFailDoorbellHistory(true)
        await cloud.setRateLimitGardenHistory(true)

        let retryDelay = await adapter.pollTick()

        #expect(retryDelay == 90)
        await adapter.stop()
    }

    @Test func startupHistoryRateLimitDelaysFirstPollingRetry() async throws {
        let cloud = RingFixtureCloud()
        await cloud.setRateLimitEventHistory(true)
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store, pollInterval: 0.2)

        try await adapter.start()
        let initialCount = await cloud.historyRequestCountValue
        #expect(initialCount == 2)
        try await Task.sleep(nanoseconds: 450_000_000)

        #expect(await cloud.historyRequestCountValue == initialCount)
        await adapter.stop()
    }

    @Test func manualRateLimitedRefreshReplacesPollingSchedule() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store, pollInterval: 0.2)
        try await adapter.start()
        await cloud.setRateLimitEventHistory(true)

        try await adapter.refreshAll()
        let countAfterManualRefresh = await cloud.historyRequestCountValue
        try await Task.sleep(nanoseconds: 450_000_000)

        #expect(await cloud.historyRequestCountValue == countAfterManualRefresh)
        await adapter.stop()
    }


    @Test func manualRateLimitWithoutRetryAfterDoesNotShortenExistingBackoff() async throws {
        let cloud = RingFixtureCloud()
        await cloud.setRateLimitGardenHistory(true)
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        try await adapter.start()
        let originalDeadline = await adapter.nextPollNotBefore
        #expect(originalDeadline != nil)

        await cloud.setRateLimitGardenOmitsRetryAfter(true)
        try await adapter.refreshAll()

        #expect(await adapter.nextPollNotBefore == originalDeadline)
        await adapter.stop()
    }

    @Test func staleCloudStateDoesNotOverwriteRecentCommandDuringSuppressionWindow() async throws {
        final class MutableDate: @unchecked Sendable {
            var date = Date(timeIntervalSince1970: 1_000)
        }
        let mutableDate = MutableDate()
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(
            http: http,
            store: store,
            commandRefreshDelay: 5,
            dateProvider: { mutableDate.date }
        )
        _ = try await adapter.discoverDevices()

        let result = try await adapter.execute(.setCameraLight(true), on: DeviceID(integrationID: "ring.test", nativeID: "48291001"))
        #expect(result.status == .completed)
        var devices = try await adapter.discoverDevices()
        #expect(devices.first { $0.nativeID == "48291001" }?.state[.cameraLightOn]?.boolValue == true)

        mutableDate.date = mutableDate.date.addingTimeInterval(6)
        devices = try await adapter.discoverDevices()
        #expect(devices.first { $0.nativeID == "48291001" }?.state[.cameraLightOn]?.boolValue == false)
    }

    @Test func cameraLightAndSirenCommandsUseCapabilityValidationAndVerifiedRefresh() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        try await adapter.start()
        let deviceID = DeviceID(integrationID: "ring.test", nativeID: "48291001")

        let lightResult = try await adapter.execute(.setCameraLight(true), on: deviceID)
        #expect(lightResult.status == .completed)
        #expect(lightResult.refreshPerformed)
        let sirenResult = try await adapter.execute(.setSiren(true), on: deviceID)
        #expect(sirenResult.status == .completed)

        let requests = await http.requests()
        let lightPut = try #require(requests.first { $0.method == .put && $0.url.path == "/clients_api/doorbots/48291001/floodlight_light_on" })
        #expect(lightPut.headers["content-type"] == "application/json")
        #expect(lightPut.body == Data("null".utf8))
        #expect(requests.contains { $0.method == .put && $0.url.path == "/clients_api/doorbots/48291001/siren_on" })

        let gardenID = DeviceID(integrationID: "ring.test", nativeID: "48291002")
        do {
            _ = try await adapter.execute(.setCameraLight(true), on: gardenID)
            Issue.record("Expected unsupported camera-light command to be rejected")
        } catch let error as CommandValidationError {
            #expect(error == .unsupportedCapability(.cameraLight))
        }
    }

    @Test func eventHistoryParsesMotionAndDingMetadata() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        try await adapter.start()
        let events = try await adapter.eventHistory(deviceID: DeviceID(integrationID: "ring.test", nativeID: "48291001"), limit: 2)
        #expect(events.count == 2)
        #expect(events[0].kind == "motion")
        #expect(events[0].recordingStatus == "ready")
        #expect(events[1].kind == "ding")
        #expect(events[1].id == "7074542152815228737")
        #expect(events[1].recordingStatus == "ready")
        #expect(events[1].occurredAt != nil)

        let requests = await http.requests()
        let eventRequest = try #require(requests.first { $0.url.path == "/clients_api/doorbots/48291001/history" && $0.url.query?.contains("limit=2") == true })
        #expect(eventRequest.url.query?.contains("limit=2") == true)
    }

    @Test func snapshotAndRecordingURLHelpersUseFreshnessBoundedRingEndpoints() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        try await adapter.start()
        let deviceID = DeviceID(integrationID: "ring.test", nativeID: "48291001")

        let snapshot = try await adapter.snapshot(deviceID: deviceID)
        #expect(snapshot == Data([0xFF, 0xD8, 0xFF, 0xD9]))
        let recording = try await adapter.recordingURL(deviceID: deviceID, dingID: "7074542152815228737")
        #expect(recording.absoluteString == "https://recordings.example.invalid/video.mp4")

        let requests = await http.requests()
        let snapshotRequest = try #require(requests.first { $0.url.path == "/snapshots/next/48291001" })
        #expect(snapshotRequest.url.query?.contains("max-wait-ms=10000") == true)
        #expect(snapshotRequest.url.query?.contains("extras=force") == true)
        #expect(snapshotRequest.url.query?.contains("after-ms=") == true)
        #expect(snapshotRequest.timeoutInterval == 11)
        let recordingRequest = try #require(requests.first { $0.url.path == "/clients_api/dings/7074542152815228737/share/play" })
        #expect(recordingRequest.url.query?.contains("disable_redirect=true") == true)
    }

    @Test func insecureRecordingURLIsRejectedBeforePlaybackHandoff() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        try await adapter.start()
        await cloud.setRecordingURLString("http://recordings.example.invalid/video.mp4")

        do {
            _ = try await adapter.recordingURL(deviceID: DeviceID(integrationID: "ring.test", nativeID: "48291001"), dingID: "7074542152815228737")
            Issue.record("Expected an insecure recording URL to be rejected")
        } catch let error as RingError {
            guard case .invalidResponse = error else {
                Issue.record("Expected invalid-response rejection, got \(error)")
                return
            }
        }
    }

    @Test func hostlessHTTPSRecordingURLsAreRejectedBeforePlaybackHandoff() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        try await adapter.start()

        for malformedURL in ["https:///video.mp4", "https://", "https://?x=1"] {
            await cloud.setRecordingURLString(malformedURL)
            do {
                _ = try await adapter.recordingURL(deviceID: DeviceID(integrationID: "ring.test", nativeID: "48291001"), dingID: "7074542152815228737")
                Issue.record("Expected hostless recording URL \(malformedURL) to be rejected")
            } catch let error as RingError {
                guard case .invalidResponse = error else {
                    Issue.record("Expected invalid-response rejection, got \(error)")
                    continue
                }
            }
        }
    }

    @Test func polledHistorySuppressesBaselineAndPublishesOnlyNewRingEvents() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        let stream = adapter.eventStream()

        try await adapter.start()
        try await adapter.refreshAll()
        await cloud.addLateMotion()
        try await adapter.refreshAll()

        let motionEvent = await nextHomeEvent(from: stream, kind: .ringMotion)
        #expect(motionEvent?.payload["ring.eventID"]?.stringValue == "987654322")
    }

    @Test func expiredRefreshTokenRequiresReauthentication() async throws {
        let cloud = RingFixtureCloud(refreshFails: true)
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "expired-access", refreshToken: "expired-refresh", expiresAt: Date().addingTimeInterval(-10))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        do {
            try await adapter.start()
            Issue.record("Expected start to require reauthentication")
        } catch let error as RingError {
            #expect(error == .reauthenticationRequired)
        }
    }

    @Test func startWithoutCredentialsCanBeRetriedAfterRefreshTokenLogin() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        let adapter = makeAdapter(http: http, store: store)

        try await adapter.start()
        let login = try await adapter.beginAuthentication(.refreshToken("raw-refresh-token"))
        #expect(login.isAuthenticated)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        #expect(devices.count == 2)
    }

    @Test func wrappedRefreshTokenSuppliesRawTokenAndHardwareID() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        let adapter = makeAdapter(http: http, store: store)
        let wrapped = Data(#"{"rt":"wrapped-refresh","hid":"wrapped-hardware"}"#.utf8).base64EncodedString()
        let result = try await adapter.beginAuthentication(.refreshToken(wrapped))
        #expect(result.isAuthenticated)

        let requests = await http.requests()
        let oauth = try #require(requests.first { $0.url.host == "oauth.ring.com" })
        let body = try #require(oauth.body)
        let json = formFields(body)
        #expect(json["grant_type"] == "refresh_token")
        #expect(json["refresh_token"] == "wrapped-refresh")
        #expect(oauth.headers["hardware_id"] == "wrapped-hardware")
        let stored = try await store.value(for: CredentialKey(rawValue: "homeos.ring.ring.test.session"), as: RingStoredSession.self)
        #expect(stored?.hardwareID == "wrapped-hardware")
    }

    @Test func ringAdapterWorksThroughHomeControllerCapabilityRouting() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "fixture-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        let persistence = try PersistenceController()
        let controller = HomeController(persistence: persistence, credentialStore: store)
        try await controller.start()
        await controller.registerAdapter(adapter)
        try await adapter.start()

        let deviceID = DeviceID(integrationID: "ring.test", nativeID: "48291001")
        var cached: Device?
        for _ in 0..<20 {
            cached = await controller.device(id: deviceID)
            if cached != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(cached?.supports(.cameraLight) == true)

        let result = try await controller.execute(.setCameraLight(true), on: deviceID)
        #expect(result.status == .completed)
        let requests = await http.requests()
        #expect(requests.contains { $0.method == .put && $0.url.path == "/clients_api/doorbots/48291001/floodlight_light_on" })
    }

    @Test func concurrentExpiredSessionsShareOneTokenRefresh() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "expired-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(-10))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)

        async let first = adapter.discoverDevices()
        async let second = adapter.discoverDevices()
        let results = try await [first, second]
        #expect(results.allSatisfy { $0.count == 2 })
        #expect(await cloud.refreshCountValue == 1)
    }

    @Test func unauthorizedSessionCreationRefreshesTokenInsteadOfReusingIt() async throws {
        let cloud = RingFixtureCloud(unauthorizedSessionOnce: true)
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "stale-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        let devices = try await adapter.discoverDevices()
        #expect(devices.count == 2)
        #expect(await cloud.refreshCountValue == 1)
        let requests = await http.requests()
        let sessionRequests = requests.filter { $0.url.path == "/clients_api/session" }
        #expect(sessionRequests.count == 2)
        #expect(sessionRequests[1].headers["authorization"] == "Bearer fixture-access-refreshed-1")
    }

    @Test func unauthorizedDeviceFetchRefreshesTokenAndRetriesOnce() async throws {
        let cloud = RingFixtureCloud(unauthorizedDeviceFetchOnce: true)
        let http = ScriptedHTTPClient { request in
            try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "stale-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(3600))), for: CredentialKey(rawValue: "homeos.ring.ring.test.session"))
        let adapter = makeAdapter(http: http, store: store)
        let devices = try await adapter.discoverDevices()
        #expect(devices.count == 2)
        #expect(await cloud.refreshCountValue == 1)
        let requests = await http.requests()
        let deviceRequests = requests.filter { $0.url.path == "/clients_api/ring_devices" }
        #expect(deviceRequests.count == 2)
        #expect(deviceRequests[1].headers["authorization"] == "Bearer fixture-access-refreshed-1")
    }


    @Test func signOutDuringTokenRefreshDoesNotRestoreCredentials() async throws {
        let cloud = RingFixtureCloud()
        let http = ScriptedHTTPClient { request in
            if request.url.host == "oauth.ring.com",
               let body = request.body,
               formFields(body)["grant_type"] == "refresh_token" {
                try await Task.sleep(nanoseconds: 150_000_000)
            }
            return try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        let key = CredentialKey(rawValue: "homeos.ring.ring.test.session")
        try await store.setValue(RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "expired-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(-10))), for: key)
        let adapter = makeAdapter(http: http, store: store)

        let refreshTask = Task {
            try? await adapter.refreshAll()
        }
        try await Task.sleep(nanoseconds: 30_000_000)
        try await adapter.signOut()
        await refreshTask.value

        let restored = try await store.value(for: key, as: RingStoredSession.self)
        #expect(restored == nil)
    }


    @Test func invalidatedQueuedRefreshDoesNotReleaseRefreshPermitTwice() async throws {
        let cloud = RingFixtureCloud()
        let concurrency = RefreshConcurrencyTracker()
        let http = ScriptedHTTPClient { request in
            if request.url.host == "oauth.ring.com",
               let body = request.body,
               formFields(body)["grant_type"] == "refresh_token" {
                await concurrency.enter()
                try await Task.sleep(nanoseconds: 80_000_000)
                await concurrency.exit()
            }
            return try await cloud.handle(request)
        }
        let store = InMemoryCredentialStore()
        let key = CredentialKey(rawValue: "homeos.ring.ring.test.session")
        let expiredSession = RingStoredSession(hardwareID: "fixture-hardware", tokens: RingTokenSet(accessToken: "expired-access", refreshToken: "fixture-refresh-1", expiresAt: Date().addingTimeInterval(-10)))
        try await store.setValue(expiredSession, for: key)
        let adapter = makeAdapter(http: http, store: store)

        let firstRefresh = Task { try? await adapter.refreshAll() }
        for _ in 0..<20 {
            if await concurrency.activeCount > 0 { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let queuedRefresh = Task { try? await adapter.refreshAll() }
        try await Task.sleep(nanoseconds: 20_000_000)
        try await adapter.signOut()
        await firstRefresh.value
        await queuedRefresh.value

        try await store.setValue(expiredSession, for: key)
        let refreshedFirst = Task { try? await adapter.refreshAll() }
        let refreshedSecond = Task { try? await adapter.refreshAll() }
        await refreshedFirst.value
        await refreshedSecond.value

        #expect(await concurrency.maximumActiveCount == 1)
    }

    private func makeAdapter(
        http: ScriptedHTTPClient,
        store: InMemoryCredentialStore,
        pollInterval: TimeInterval = 3600,
        commandRefreshDelay: TimeInterval = 0,
        dateProvider: @escaping @Sendable () -> Date = Date.init
    ) -> RingAdapter {
        RingAdapter(
            instance: IntegrationInstance(id: "ring.test", kind: .ring, displayName: "Ring"),
            credentialStore: store,
            client: RingAPIClient(httpClient: http),
            pollInterval: pollInterval,
            commandRefreshDelay: commandRefreshDelay,
            sleep: { _ in },
            dateProvider: dateProvider
        )
    }

    private func loadRingDevicesFixture() throws -> JSONValue {
        let url = try #require(Bundle.module.url(forResource: "ring-devices-synthetic", withExtension: "json", subdirectory: "Fixtures/ring"))
        return try JSONValue.decode(data: Data(contentsOf: url))
    }
}


private func nextHealth(from stream: AsyncStream<AdapterHealth>, state: AdapterHealthState) async -> AdapterHealth? {
    await withTaskGroup(of: AdapterHealth?.self) { group in
        group.addTask {
            var iterator = stream.makeAsyncIterator()
            while let health = await iterator.next() {
                if health.state == state {
                    return health
                }
            }
            return nil
        }
        group.addTask {
            try? await Task.sleep(nanoseconds: 500_000_000)
            return nil
        }
        let result = await group.next() ?? nil
        group.cancelAll()
        return result
    }
}

private func nextHomeEvent(from stream: AsyncStream<AdapterEvent>, kind: HomeEventKind) async -> HomeEvent? {
    await withTaskGroup(of: HomeEvent?.self) { group in
        group.addTask {
            var iterator = stream.makeAsyncIterator()
            while let event = await iterator.next() {
                if case .homeEvent(let homeEvent) = event, homeEvent.kind == kind {
                    return homeEvent
                }
            }
            return nil
        }
        group.addTask {
            try? await Task.sleep(nanoseconds: 500_000_000)
            return nil
        }
        let result = await group.next() ?? nil
        group.cancelAll()
        return result
    }
}

private func formFields(_ body: Data) -> [String: String] {
    let text = String(decoding: body, as: UTF8.self)
    var fields: [String: String] = [:]
    for pair in text.split(separator: "&") {
        let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
        guard let name = parts.first else { continue }
        let value = parts.count > 1 ? parts[1] : ""
        fields[name.removingPercentEncoding ?? name] = value.removingPercentEncoding ?? value
    }
    return fields
}

private extension AuthenticationContinuation {
    var isAuthenticated: Bool {
        if case .authenticated = self { return true }
        return false
    }
}


actor RefreshConcurrencyTracker {
    private(set) var activeCount = 0
    private(set) var maximumActiveCount = 0

    func enter() {
        activeCount += 1
        maximumActiveCount = max(maximumActiveCount, activeCount)
    }

    func exit() {
        activeCount -= 1
    }
}

actor RingFixtureCloud {
    let require2FA: Bool
    let refreshFails: Bool
    private var refreshCount = 0
    private var unauthorizedDeviceFetchOnce: Bool
    private var unauthorizedSessionOnce: Bool
    private var lateMotion = false
    private var failAllRequests = false
    private var rateLimitAllRequests = false
    private var unauthorizedAllRequests = false
    private var unauthorizedEventHistory = false
    private var failEventHistory = false
    private var rateLimitEventHistory = false
    private var failDoorbellHistory = false
    private var rateLimitGardenHistory = false
    private var rateLimitGardenOmitsRetryAfter = false
    private var recordingURLString = "https://recordings.example.invalid/video.mp4"
    private var historyRequestCount = 0

    var historyRequestCountValue: Int { historyRequestCount }

    var refreshCountValue: Int { refreshCount }

    init(require2FA: Bool = false, refreshFails: Bool = false, unauthorizedDeviceFetchOnce: Bool = false, unauthorizedSessionOnce: Bool = false) {
        self.require2FA = require2FA
        self.refreshFails = refreshFails
        self.unauthorizedDeviceFetchOnce = unauthorizedDeviceFetchOnce
        self.unauthorizedSessionOnce = unauthorizedSessionOnce
    }

    func addLateMotion() {
        lateMotion = true
    }

    func setFailAllRequests(_ value: Bool) {
        failAllRequests = value
    }

    func setRateLimitAllRequests(_ value: Bool) {
        rateLimitAllRequests = value
    }

    func setUnauthorizedAllRequests(_ value: Bool) {
        unauthorizedAllRequests = value
    }

    func setUnauthorizedEventHistory(_ value: Bool) {
        unauthorizedEventHistory = value
    }

    func setFailEventHistory(_ value: Bool) {
        failEventHistory = value
    }

    func setRateLimitEventHistory(_ value: Bool) {
        rateLimitEventHistory = value
    }

    func setFailDoorbellHistory(_ value: Bool) {
        failDoorbellHistory = value
    }

    func setRateLimitGardenHistory(_ value: Bool) {
        rateLimitGardenHistory = value
    }

    func setRateLimitGardenOmitsRetryAfter(_ value: Bool) {
        rateLimitGardenOmitsRetryAfter = value
    }

    func setRecordingURLString(_ value: String) {
        recordingURLString = value
    }

    func handle(_ request: HTTPRequest) throws -> HTTPResponse {
        if rateLimitAllRequests {
            return HTTPResponse(statusCode: 429, headers: ["Retry-After": "120"], body: Data())
        }
        if unauthorizedAllRequests, request.url.host != "oauth.ring.com" {
            return HTTPResponse(statusCode: 401, headers: [:], body: Data())
        }
        if failAllRequests {
            return HTTPResponse(statusCode: 500, headers: [:], body: Data())
        }
        if request.url.path.hasSuffix("/history") {
            historyRequestCount += 1
        }
        if unauthorizedEventHistory, request.url.path.hasSuffix("/history") {
            return HTTPResponse(statusCode: 401, headers: [:], body: Data())
        }
        if failEventHistory, request.url.path.hasSuffix("/history") {
            return HTTPResponse(statusCode: 500, headers: [:], body: Data())
        }
        if rateLimitEventHistory, request.url.path.hasSuffix("/history") {
            return HTTPResponse(statusCode: 429, headers: ["Retry-After": "90"], body: Data())
        }
        if failDoorbellHistory, request.url.path == "/clients_api/doorbots/48291001/history" {
            return HTTPResponse(statusCode: 500, headers: [:], body: Data())
        }
        if rateLimitGardenHistory, request.url.path == "/clients_api/doorbots/48291002/history" {
            let headers = rateLimitGardenOmitsRetryAfter ? [:] : ["Retry-After": "90"]
            return HTTPResponse(statusCode: 429, headers: headers, body: Data())
        }
        if request.url.host == "oauth.ring.com" {
            return oauthResponse(request)
        }
        switch request.url.path {
        case "/clients_api/session":
            if unauthorizedSessionOnce {
                unauthorizedSessionOnce = false
                return HTTPResponse(statusCode: 401, headers: [:], body: Data())
            }
            return jsonResponse(raw: #"{"profile":{"id":1,"email":"fixture@example.invalid"}}"#)
        case "/clients_api/ring_devices":
            if unauthorizedDeviceFetchOnce {
                unauthorizedDeviceFetchOnce = false
                return HTTPResponse(statusCode: 401, headers: [:], body: Data())
            }
            return HTTPResponse(statusCode: 200, headers: ["content-type": "application/json"], body: ringDevicesBody)
        case "/clients_api/doorbots/48291001/history":
            return jsonResponse(raw: #"""
[
  {
    "answered": false,
    "created_at": "2025-01-02T03:04:05.000Z",
    "events": [],
    "favorite": false,
    "id": 987654321,
    "kind": "motion",
    "recording": { "status": "ready" },
    "snapshot_url": ""
  },
  {
    "answered": false,
    "created_at": "2025-01-02T03:05:05.000Z",
    "events": [],
    "favorite": false,
    "id": 7074542152815228737,
    "kind": "ding",
    "recording": { "status": "ready" },
    "snapshot_url": ""
  }\#(lateMotion ? #"""
  ,{
    "answered": false,
    "created_at": "2025-01-02T03:06:05.000Z",
    "events": [],
    "favorite": false,
    "id": 987654322,
    "kind": "motion",
    "recording": { "status": "ready" },
    "snapshot_url": ""
  }
  """# : "")
]
"""#)
        case "/clients_api/doorbots/48291002/history":
            return jsonResponse(raw: "[]")
        case "/clients_api/doorbots/48291001/floodlight_light_on", "/clients_api/doorbots/48291001/floodlight_light_off", "/clients_api/doorbots/48291001/siren_on", "/clients_api/doorbots/48291001/siren_off":
            return HTTPResponse(statusCode: 204, headers: [:], body: Data())
        case "/snapshots/next/48291001":
            return HTTPResponse(statusCode: 200, headers: ["content-type": "image/jpeg"], body: Data([0xFF, 0xD8, 0xFF, 0xD9]))
        case "/clients_api/dings/7074542152815228737/share/play":
            return jsonResponse(["url": .string(recordingURLString)])
        default:
            return HTTPResponse(statusCode: 404, headers: [:], body: Data())
        }
    }

    private func oauthResponse(_ request: HTTPRequest) -> HTTPResponse {
        guard let body = request.body else {
            return HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"error":"invalid_request"}"#.utf8))
        }
        let json = formFields(body)
        if json["grant_type"] == "refresh_token" {
            if refreshFails {
                return HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"error":"invalid_grant"}"#.utf8))
            }
            refreshCount += 1
            return tokenResponse(access: "fixture-access-refreshed-\(refreshCount)", refresh: "fixture-refresh-rotated-\(refreshCount)")
        }
        if require2FA, (request.headers["2fa-code"] ?? "").isEmpty {
            return HTTPResponse(statusCode: 412, headers: [:], body: Data(#"{"tsv_state":"sms","phone":"+44 *** *** 0000","next_time_in_secs":30}"#.utf8))
        }
        if require2FA, request.headers["2fa-code"] != "123456" {
            return HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"error":"Verification Code is invalid"}"#.utf8))
        }
        return tokenResponse(access: "fixture-access", refresh: "fixture-refresh-1")
    }

    private func tokenResponse(access: String, refresh: String) -> HTTPResponse {
        jsonResponse([
            "access_token": .string(access),
            "refresh_token": .string(refresh),
            "expires_in": .number(3600),
            "scope": .string("client"),
            "token_type": .string("Bearer")
        ])
    }


    private func jsonResponse(raw: String) -> HTTPResponse {
        HTTPResponse(statusCode: 200, headers: ["content-type": "application/json"], body: Data(raw.utf8))
    }

    private func jsonResponse(_ object: [String: JSONValue]) -> HTTPResponse {
        let body = (try? JSONValue.object(object).encodedData()) ?? Data()
        return HTTPResponse(statusCode: 200, headers: ["content-type": "application/json"], body: body)
    }

    private var ringDevicesBody: Data {
        let fixtureURL = Bundle.module.url(forResource: "ring-devices-synthetic", withExtension: "json", subdirectory: "Fixtures/ring")
        return fixtureURL.flatMap { try? Data(contentsOf: $0) } ?? Data()
    }
}
