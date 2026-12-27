import Foundation
import Testing
@testable import HomeCore

/// Fixture Ring signalling socket: records sent JSON and replays scripted
/// server messages. Closing it ends `receive`.
actor FixtureRingSignallingSocket: RingSignallingSocket {
    private(set) var sent: [JSONValue] = []
    private var inbox: [String] = []
    private var waiters: [CheckedContinuation<String?, Never>] = []
    private(set) var closed = false

    func send(_ text: String) async throws {
        sent.append(try JSONValue.decode(string: text))
    }

    func receive() async throws -> String {
        if let next = inbox.first {
            inbox.removeFirst()
            return next
        }
        if closed { throw URLError(.networkConnectionLost) }
        let message = await withCheckedContinuation { waiters.append($0) }
        guard let message else { throw URLError(.networkConnectionLost) }
        return message
    }

    func close() async {
        closed = true
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume(returning: nil) }
    }

    func deliver(_ object: JSONValue) throws {
        let text = try object.encodedString()
        if waiters.isEmpty {
            inbox.append(text)
        } else {
            waiters.removeFirst().resume(returning: text)
        }
    }

    func methods() -> [String] { sent.compactMap { $0["method"]?.stringValue } }
}

actor FixtureRingPeer: RingLivePeer {
    static let offer = "v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111 0\r\na=sendrecv\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\na=recvonly\r\n"
    private(set) var remoteAnswer: String?
    private(set) var remoteCandidates: [(String, Int)] = []
    private(set) var microphoneEnabled = false
    private(set) var closed = false
    var failAnswer = false

    func createOffer() async throws -> String { Self.offer }
    func setRemoteAnswer(_ sdp: String) async throws {
        if failAnswer { throw URLError(.cannotDecodeContentData) }
        remoteAnswer = sdp
    }
    func addRemoteCandidate(_ candidate: String, mLineIndex: Int) async throws { remoteCandidates.append((candidate, mLineIndex)) }
    func setMicrophoneEnabled(_ enabled: Bool) async { microphoneEnabled = enabled }
    func close() async { closed = true }
    func setFailAnswer() { failAnswer = true }
}

final class StateRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [RingLiveViewState] = []
    func record(_ state: RingLiveViewState) { lock.lock(); values.append(state); lock.unlock() }
    var states: [RingLiveViewState] { lock.lock(); defer { lock.unlock() }; return values }
}

struct RingLiveViewSessionTests {
    private let doorbotID = 123456
    private let dialogID = UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!

    private func makeSession(socket: FixtureRingSignallingSocket, peer: FixtureRingPeer, recorder: StateRecorder, timeout: Double = 30) -> RingLiveViewSession {
        RingLiveViewSession(doorbotID: doorbotID, socket: socket, peer: peer, dialogID: dialogID, pingIntervalSeconds: 0.05, connectTimeoutSeconds: timeout) { recorder.record($0) }
    }

    private func message(_ method: String, _ body: [String: JSONValue]) -> JSONValue {
        var body = body
        body["doorbot_id"] = .number(Double(doorbotID))
        return .object(["method": .string(method), "dialog_id": .string("server"), "body": .object(body)])
    }

    private func waitUntil(_ condition: @Sendable () async -> Bool) async {
        for _ in 0..<200 {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    @Test func webSocketRequestCarriesTicketAndRingUserAgent() throws {
        let request = try #require(RingLiveSignalling.webSocketRequest(ticket: "t/1+2", clientID: dialogID))
        let url = try #require(request.url?.absoluteString)
        #expect(url.hasPrefix("wss://api.prod.signalling.ring.devices.a2z.com:443/ws?api_version=4.0&auth_type=ring_solutions&client_id=ring_site-00000000-0000-0000-0000-0000000000aa&token="))
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "android:com.ringapp")
    }

    @Test func signallingTicketIsAnAuthenticatedPostToRingsTicketEndpoint() async throws {
        let client = ScriptedHTTPClient { request in
            HTTPResponse(statusCode: 200, headers: [:], body: Data(#"{"ticket":"fixture-ticket"}"#.utf8))
        }
        let api = RingAPIClient(httpClient: client)
        #expect(try await api.signallingTicket(accessToken: "fixture-access", hardwareID: "fixture-hw") == "fixture-ticket")
        let request = try #require(await client.requests().first)
        #expect(request.url == RingLiveSignalling.ticketURL)
        #expect(request.method == .post)
        #expect(request.headers["authorization"] == "Bearer fixture-access")
        #expect(request.headers["hardware_id"] == "fixture-hw")

        let empty = RingAPIClient(httpClient: ScriptedHTTPClient { _ in HTTPResponse(statusCode: 200, headers: [:], body: Data("{}".utf8)) })
        await #expect(throws: (any Error).self) { _ = try await empty.signallingTicket(accessToken: "a", hardwareID: "h") }
    }

    @Test func answerNormalisationFixesRecvonlySectionsOnly() {
        let answer = "v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=sendrecv\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\na=sendrecv\r\n"
        let fixed = RingLiveSignalling.normalisedAnswer(answer, offer: FixtureRingPeer.offer)
        #expect(fixed == "v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=sendrecv\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\na=sendonly\r\n")
    }

    @Test func fullLifecycleMatchesRingMessageShapes() async throws {
        let socket = FixtureRingSignallingSocket()
        let peer = FixtureRingPeer()
        let recorder = StateRecorder()
        let session = makeSession(socket: socket, peer: peer, recorder: recorder)

        await session.localCandidate("candidate:early", mLineIndex: 0)
        await session.start()
        let sent = await socket.sent
        #expect(sent.first == .object([
            "method": .string("live_view"),
            "dialog_id": .string("00000000-0000-0000-0000-0000000000aa"),
            "body": .object([
                "doorbot_id": .number(123456),
                "stream_options": .object(["audio_enabled": .bool(true), "video_enabled": .bool(true)]),
                "sdp": .string(FixtureRingPeer.offer)
            ])
        ]))
        // Candidates gathered before the offer went out are sent after it.
        #expect(sent.dropFirst().first?["body"]?["ice"]?.stringValue == "candidate:early")
        let encoded = try #require(try sent.first?.encodedString())
        #expect(encoded.contains(#""doorbot_id":123456"#))

        try await socket.deliver(message("session_created", ["session_id": .string("S1")]))
        try await socket.deliver(message("sdp", ["session_id": .string("S1"), "sdp": .string("v=0\r\nm=audio 9 X 111\r\na=sendrecv\r\nm=video 9 X 96\r\na=sendrecv\r\n"), "type": .string("answer")]))
        try await socket.deliver(message("ice", ["session_id": .string("S1"), "ice": .string("candidate:remote"), "mlineindex": .number(1)]))
        try await socket.deliver(message("ice", ["session_id": .string("OTHER"), "ice": .string("candidate:ignored"), "mlineindex": .number(0)]))
        try await socket.deliver(.object(["method": .string("ice"), "body": .object(["doorbot_id": .number(999), "ice": .string("candidate:other-camera"), "mlineindex": .number(0)])]))
        await waitUntil {
            let candidates = await peer.remoteCandidates.count
            let methods = await socket.methods()
            return candidates == 1 && methods.contains("stream_options")
        }

        #expect(await peer.remoteAnswer?.contains("a=sendonly") == true)
        #expect(await peer.remoteCandidates.map(\.0) == ["candidate:remote"])
        let activation = await socket.sent.first { $0["method"]?.stringValue == "activate_session" }
        #expect(activation?["body"] == .object(["doorbot_id": .number(123456), "session_id": .string("S1")]))

        await session.peerEvent(.connected)
        #expect(recorder.states == [.connecting, .live])

        // Push-to-talk waits for camera_connected before un-muting the camera speaker.
        await session.setTalking(true)
        #expect(await peer.microphoneEnabled)
        #expect(!(await socket.methods()).contains("camera_options"))
        try await socket.deliver(message("notification", ["session_id": .string("S1"), "text": .string("camera_connected")]))
        await waitUntil { (await socket.methods()).contains("camera_options") }
        let options = await socket.sent.first { $0["method"]?.stringValue == "camera_options" }
        #expect(options?["body"]?["stealth_mode"] == .bool(false))
        await session.setTalking(false)
        #expect(await peer.microphoneEnabled == false)

        try await socket.deliver(message("ping", ["session_id": .string("S1")]))
        await waitUntil {
            let methods = await socket.methods()
            return methods.contains("pong") && methods.contains("ping")
        }

        await session.stop()
        #expect(recorder.states == [.connecting, .live, .ended])
        #expect(await socket.methods().last == "close")
        #expect(await socket.closed)
        #expect(await peer.closed)
        // A second stop or late peer event does not resurrect or re-close the call.
        await session.stop()
        await session.peerEvent(.connected)
        #expect(recorder.states == [.connecting, .live, .ended])
    }

    @Test func failuresAreReportedAndTearDownTheCall() async throws {
        // Ring closes before the call is live.
        let socket = FixtureRingSignallingSocket()
        let peer = FixtureRingPeer()
        let recorder = StateRecorder()
        let session = makeSession(socket: socket, peer: peer, recorder: recorder)
        await session.start()
        try await socket.deliver(message("close", [:]))
        await waitUntil { await peer.closed }
        #expect(recorder.states == [.connecting, .failed("Ring ended the live view before it started.")])

        // An unusable answer.
        let socket2 = FixtureRingSignallingSocket()
        let peer2 = FixtureRingPeer()
        await peer2.setFailAnswer()
        let recorder2 = StateRecorder()
        let session2 = makeSession(socket: socket2, peer: peer2, recorder: recorder2)
        await session2.start()
        try await socket2.deliver(message("session_started", ["session_id": .string("S2")]))
        try await socket2.deliver(message("sdp", ["session_id": .string("S2"), "sdp": .string("v=0")]))
        await waitUntil { await peer2.closed }
        #expect(recorder2.states.last == .failed("The camera’s stream format isn’t supported."))

        // No answer at all within the connect timeout.
        let socket3 = FixtureRingSignallingSocket()
        let peer3 = FixtureRingPeer()
        let recorder3 = StateRecorder()
        let session3 = makeSession(socket: socket3, peer: peer3, recorder: recorder3, timeout: 0.05)
        await session3.start()
        await waitUntil { await peer3.closed }
        #expect(recorder3.states.last == .failed("The camera didn’t answer in time."))
        _ = session3
        _ = session
    }

    @Test func sdpBeforeSessionCreatedStillAppliesTheAnswer() async throws {
        let socket = FixtureRingSignallingSocket()
        let peer = FixtureRingPeer()
        let recorder = StateRecorder()
        let session = makeSession(socket: socket, peer: peer, recorder: recorder)
        await session.start()
        try await socket.deliver(message("sdp", ["session_id": .string("S9"), "sdp": .string("v=0\r\nm=audio 9 X 111\r\na=sendrecv\r\nm=video 9 X 96\r\na=sendrecv\r\n"), "type": .string("answer")]))
        await waitUntil { await peer.remoteAnswer != nil }
        #expect(await peer.remoteAnswer?.contains("a=sendonly") == true)
        await session.peerEvent(.connected)
        #expect(recorder.states == [.connecting, .live])
        await session.stop()
    }
}
