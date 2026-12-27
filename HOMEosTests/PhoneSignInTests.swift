import Foundation
import HomeCore
import Testing
import UIKit
@testable import HOMEos

final class FakePhoneSignInListener: PhoneSignInListening {
    private(set) var started = false
    private(set) var stopCount = 0

    func start(handler: @escaping @MainActor (PhoneSignInHTTPRequest, String) async -> Data) async throws -> UInt16 {
        started = true
        return 8123
    }

    func stop() { stopCount += 1 }
}

struct PhoneSignInSessionTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func tokensAreLongRandomAndURLSafe() {
        let tokens = Set((0..<50).map { _ in PhoneSignInSession.randomToken() })
        #expect(tokens.count == 50)
        for token in tokens {
            #expect(token.count == 43)
            #expect(token.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        }
    }

    @Test func requestsWithoutTheExactTokenAreNotFound() {
        var session = PhoneSignInSession(now: start, token: "secret-token")
        #expect(session.authorize(method: "GET", path: "/", now: start) == .notFound)
        #expect(session.authorize(method: "GET", path: "/secret-tokeX", now: start) == .notFound)
        #expect(session.authorize(method: "GET", path: "/favicon.ico", now: start) == .notFound)
        #expect(session.authorize(method: "POST", path: "/secret-token/other", now: start) == .notFound)
        #expect(session.authorize(method: "GET", path: "/secret-token", now: start) == .allowed(.form))
    }

    @Test func tokenExpiresAfterFiveMinutesAndStaysClosed() {
        var session = PhoneSignInSession(now: start, token: "t")
        #expect(session.authorize(method: "GET", path: "/t", now: start.addingTimeInterval(299)) == .allowed(.form))
        #expect(session.authorize(method: "GET", path: "/t", now: start.addingTimeInterval(300)) == .expired)
        #expect(session.isClosed)
        #expect(session.authorize(method: "GET", path: "/t", now: start) == .alreadyUsed)
    }

    @Test func credentialsAreSingleUseAndCodeOnlyWhenAsked() {
        var session = PhoneSignInSession(now: start, token: "t")
        #expect(session.authorize(method: "POST", path: "/t/code", now: start) == .alreadyUsed)
        #expect(session.authorize(method: "POST", path: "/t/signin", now: start) == .allowed(.submitCredentials))
        #expect(session.authorize(method: "POST", path: "/t/signin", now: start) == .alreadyUsed)
        session.markAwaitingCode()
        #expect(session.authorize(method: "POST", path: "/t/code", now: start) == .allowed(.submitCode))
        #expect(session.authorize(method: "POST", path: "/t/code", now: start) == .alreadyUsed)
    }

    @Test func httpParsingWaitsForTheBodyAndDecodesForms() throws {
        let body = "email=a%40b.example&password=p%26w+x"
        let head = "POST /t/signin HTTP/1.1\r\nHost: x\r\nContent-Length: \(body.utf8.count)\r\n\r\n"
        #expect(try PhoneSignInHTTPRequest.parse(Data((head + body.prefix(10)).utf8)) == nil)
        let full = head + body
        let request = try #require(try PhoneSignInHTTPRequest.parse(Data(full.utf8)))
        #expect(request.method == "POST")
        #expect(request.path == "/t/signin")
        #expect(request.form == ["email": "a@b.example", "password": "p&w x"])
        #expect(throws: PhoneSignInHTTPError.self) { try PhoneSignInHTTPRequest.parse(Data(count: PhoneSignInHTTPRequest.maximumSize + 1)) }
    }

    @Test func pagesEscapeDeviceTextAndForbidCachingAndReferrers() {
        let page = String(decoding: PhoneSignInPage.message(title: "x", text: "<script>"), as: UTF8.self)
        #expect(page.contains("&lt;script&gt;"))
        #expect(page.contains("Cache-Control: no-store"))
        #expect(page.contains("Referrer-Policy: no-referrer"))
    }
}

@MainActor
struct PhoneSignInControllerTests {
    private func makeCoordinator() async -> (IntegrationSettingsCoordinator, FakeIntegrationSettingsBackend, IntegrationInstance) {
        let instance = IntegrationAdapterFactory.makeInstance(kind: .hive)
        let backend = FakeIntegrationSettingsBackend(integrations: [instance], health: [instance.id: instance.health])
        let coordinator = IntegrationSettingsCoordinator(backend: backend)
        await coordinator.reload()
        coordinator.startAuthentication(for: instance.id)
        return (coordinator, backend, instance)
    }

    private func token(of controller: PhoneSignInController) throws -> String {
        try #require(controller.url?.lastPathComponent)
    }

    @Test func phoneCredentialsGoThroughTheExistingSignInFlowAndStopOnSuccess() async throws {
        let (coordinator, backend, _) = await makeCoordinator()
        let listener = FakePhoneSignInListener()
        let controller = PhoneSignInController(makeListener: { listener }, localAddress: { "192.168.1.20" })
        await controller.start(coordinator: coordinator)
        #expect(controller.status == .waiting)
        #expect(controller.url?.absoluteString.hasPrefix("http://192.168.1.20:8123/") == true)
        #expect(controller.qrImage != nil)

        let token = try token(of: controller)
        let formPage = String(decoding: await controller.handle(PhoneSignInHTTPRequest(method: "GET", path: "/\(token)", form: [:]), remote: "192.168.1.33"), as: UTF8.self)
        #expect(formPage.contains("password") || formPage.contains("Password") || formPage.contains("Sign in"))
        #expect(controller.status == .phoneOpened(from: "192.168.1.33"))

        let request = PhoneSignInHTTPRequest(method: "POST", path: "/\(token)/signin", form: ["email": "owner@example.invalid", "password": "fixture-pw"])
        let page = String(decoding: await controller.handle(request, remote: "192.168.1.33"), as: UTF8.self)

        #expect(await backend.beginInputs == [.usernamePassword(username: "owner@example.invalid", password: "fixture-pw")])
        #expect(page.contains("is signed in"))
        #expect(!page.contains("fixture-pw"))
        #expect(controller.status == .finished(success: true, message: "Hive is signed in."))
        #expect(controller.lastClient == "192.168.1.33")
        #expect(listener.stopCount == 1)
        #expect(controller.url == nil)
        #expect(!coordinator.secretStore.occupancy.hasAnySecret)

        // The used token is dead even if the listener were still reachable.
        let replay = String(decoding: await controller.handle(request, remote: "192.168.1.33"), as: UTF8.self)
        #expect(replay.contains("410"))
    }

    @Test func cancelTimeoutAndBackgroundingStopTheListener() async throws {
        let (coordinator, _, _) = await makeCoordinator()

        let cancelled = FakePhoneSignInListener()
        let a = PhoneSignInController(makeListener: { cancelled }, localAddress: { "10.0.0.2" })
        await a.start(coordinator: coordinator)
        a.cancel()
        #expect(cancelled.stopCount == 1)
        #expect(a.status == .stopped("Phone sign-in cancelled."))

        let timedOut = FakePhoneSignInListener()
        let b = PhoneSignInController(makeListener: { timedOut }, localAddress: { "10.0.0.2" }, lifetime: 0.05)
        await b.start(coordinator: coordinator)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(timedOut.stopCount == 1)
        #expect(b.url == nil)

        let backgrounded = FakePhoneSignInListener()
        let c = PhoneSignInController(makeListener: { backgrounded }, localAddress: { "10.0.0.2" })
        await c.start(coordinator: coordinator)
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(backgrounded.stopCount == 1)

        let noWiFi = FakePhoneSignInListener()
        let d = PhoneSignInController(makeListener: { noWiFi }, localAddress: { nil })
        await d.start(coordinator: coordinator)
        #expect(!noWiFi.started)
        #expect(d.status == .stopped("Connect this iPad to Wi-Fi to sign in with a phone."))
    }

    @Test func expiredLinkIsRejectedAndStops() async throws {
        let (coordinator, backend, _) = await makeCoordinator()
        var clock = Date(timeIntervalSince1970: 0)
        let listener = FakePhoneSignInListener()
        let controller = PhoneSignInController(makeListener: { listener }, localAddress: { "10.0.0.2" }, now: { clock })
        await controller.start(coordinator: coordinator)
        let token = try token(of: controller)
        clock = clock.addingTimeInterval(301)
        let page = String(decoding: await controller.handle(PhoneSignInHTTPRequest(method: "POST", path: "/\(token)/signin", form: ["email": "a", "password": "b"]), remote: "10.0.0.9"), as: UTF8.self)
        #expect(page.contains("410"))
        #expect(await backend.beginInputs.isEmpty)
        #expect(listener.stopCount == 1)
    }
}
