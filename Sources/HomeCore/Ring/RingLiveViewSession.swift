import Foundation

/// The Ring signalling WebSocket, abstracted so the session lifecycle can be
/// protocol-tested without a network. `receive` throws once the socket closes.
public protocol RingSignallingSocket: Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> String
    func close() async
}

/// The WebRTC peer connection, abstracted away from the WebRTC framework (which
/// is linked only into the app). Local ICE candidates and connection-state
/// changes are reported back through `RingLiveViewSession`.
public protocol RingLivePeer: Sendable {
    /// Creates the offer (audio `sendrecv`, video `recvonly`) and installs it
    /// as the local description.
    func createOffer() async throws -> String
    func setRemoteAnswer(_ sdp: String) async throws
    func addRemoteCandidate(_ candidate: String, mLineIndex: Int) async throws
    /// Enables or disables the outgoing microphone track (push-to-talk).
    func setMicrophoneEnabled(_ enabled: Bool) async
    func close() async
}

public struct RingLiveViewTicket: Sendable {
    public let ticket: String
    public let doorbotID: Int

    public init(ticket: String, doorbotID: Int) {
        self.ticket = ticket
        self.doorbotID = doorbotID
    }
}

public enum RingLiveViewState: Equatable, Sendable {
    case connecting
    case live
    case failed(String)
    case ended
}

public enum RingPeerConnectionEvent: Sendable {
    case connected
    case failed
    case closed
}

/// Ring's own live-view signalling (`wss://api.prod.signalling.ring.devices.a2z.com`),
/// following the message shapes of ring-client-api's `WebrtcConnection`
/// (MIT) and python-ring-doorbell. See docs/research-notes/ring-webrtc.md §3.
public enum RingLiveSignalling {
    public static let ticketURL = URL(string: "https://prd-api-us.prd.rings.solutions/api/v1/clap/ticket/request/signalsocket")!

    public static func webSocketRequest(ticket: String, clientID: UUID = UUID()) -> URLRequest? {
        var components = URLComponents()
        components.scheme = "wss"
        components.host = "api.prod.signalling.ring.devices.a2z.com"
        components.port = 443
        components.path = "/ws"
        components.queryItems = [
            URLQueryItem(name: "api_version", value: "4.0"),
            URLQueryItem(name: "auth_type", value: "ring_solutions"),
            URLQueryItem(name: "client_id", value: "ring_site-\(clientID.uuidString.lowercased())"),
            URLQueryItem(name: "token", value: ticket)
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        // Ring closes the socket immediately without this User-Agent.
        request.setValue("android:com.ringapp", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Ring may answer `sendrecv` for a section the offer made `recvonly`; RFC 3264
    /// requires `sendonly`. Mirrors python-ring-doorbell's `force_correct_sdp_answer`.
    public static func normalisedAnswer(_ answer: String, offer: String) -> String {
        let offerDirections = sectionDirections(offer)
        let separator = answer.contains("\r\n") ? "\r\n" : "\n"
        var section = -1
        let lines = answer.components(separatedBy: separator).map { line -> String in
            if line.hasPrefix("m=") { section += 1 }
            if line == "a=sendrecv", section >= 0, section < offerDirections.count, offerDirections[section] == "recvonly" {
                return "a=sendonly"
            }
            return line
        }
        return lines.joined(separator: separator)
    }

    private static func sectionDirections(_ sdp: String) -> [String] {
        var directions: [String] = []
        for line in sdp.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("m=") {
                directions.append("sendrecv")
            } else if let last = directions.indices.last, ["a=sendrecv", "a=sendonly", "a=recvonly", "a=inactive"].contains(String(line)) {
                directions[last] = String(line.dropFirst(2))
            }
        }
        return directions
    }
}

/// One foreground Ring live-view call: offer → `live_view`, trickle ICE both
/// ways, answer → `activate_session` + `stream_options`, 5 s session pings,
/// `camera_options stealth_mode:false` before the first push-to-talk, and a
/// `close` message on teardown. Never retries on its own.
public actor RingLiveViewSession {
    private let doorbotID: Int
    private let socket: any RingSignallingSocket
    private let peer: any RingLivePeer
    private let dialogID: String
    private let pingInterval: UInt64
    private let connectTimeout: UInt64
    private let onState: @Sendable (RingLiveViewState) -> Void

    private(set) var state: RingLiveViewState = .connecting
    private var offer: String?
    private var sessionID: String?
    private var pendingLocalCandidates: [(String, Int)] = []
    private var cameraConnected = false
    private var speakerActivated = false
    private var talkRequested = false
    /// Every Talk press/release bumps this. Any in-flight press that resumes
    /// after an await and finds a newer generation disables the mic instead of
    /// enabling it.
    private var talkGeneration = 0
    private var tasks: [Task<Void, Never>] = []
    /// Single bounded cleanup task shared by concurrent `stop()`/failure
    /// callers.
    private var finishTask: Task<Void, Never>?

    public init(
        doorbotID: Int,
        socket: any RingSignallingSocket,
        peer: any RingLivePeer,
        dialogID: UUID = UUID(),
        pingIntervalSeconds: Double = 5,
        connectTimeoutSeconds: Double = 25,
        onState: @escaping @Sendable (RingLiveViewState) -> Void
    ) {
        self.doorbotID = doorbotID
        self.socket = socket
        self.peer = peer
        self.dialogID = dialogID.uuidString.lowercased()
        self.pingInterval = UInt64(pingIntervalSeconds * 1_000_000_000)
        self.connectTimeout = UInt64(connectTimeoutSeconds * 1_000_000_000)
        self.onState = onState
    }

    public func start() async {
        onState(.connecting)
        do {
            let sdp = try await peer.createOffer()
            offer = sdp
            try await send([
                "method": .string("live_view"),
                "dialog_id": .string(dialogID),
                "body": .object([
                    "doorbot_id": .number(Double(doorbotID)),
                    "stream_options": .object(["audio_enabled": .bool(true), "video_enabled": .bool(true)]),
                    "sdp": .string(sdp)
                ])
            ])
            let queued = pendingLocalCandidates
            pendingLocalCandidates = []
            for (candidate, index) in queued {
                try await sendCandidate(candidate, mLineIndex: index)
            }
        } catch {
            RingDiagnostics.log.info("live start failed: \(RingDiagnostics.describe(error), privacy: .public)")
            await fail("Couldn’t start the live view.")
            return
        }
        tasks.append(Task { [weak self] in await self?.receiveLoop() })
        tasks.append(Task { [weak self] in await self?.pingLoop() })
        tasks.append(Task { [weak self] in await self?.connectTimeoutWatch() })
    }

    public func localCandidate(_ candidate: String, mLineIndex: Int) async {
        guard isActive else { return }
        guard offer != nil else {
            pendingLocalCandidates.append((candidate, mLineIndex))
            return
        }
        try? await sendCandidate(candidate, mLineIndex: mLineIndex)
    }

    public func peerEvent(_ event: RingPeerConnectionEvent) async {
        switch event {
        case .connected:
            guard state == .connecting else { return }
            setState(.live)
        case .failed:
            await fail("The live view connection failed.")
        case .closed:
            await finish(.ended)
        }
    }

    /// Push-to-talk with a generation per press/release. Releasing (or any
    /// cancel/teardown) disables the microphone immediately; pressing enables
    /// it only after speaker activation succeeds and only if this press is
    /// still the latest one once every await has returned.
    public func setTalking(_ talking: Bool) async {
        talkGeneration &+= 1
        let generation = talkGeneration
        guard talking, state == .live else {
            talkRequested = false
            await peer.setMicrophoneEnabled(false)
            return
        }
        talkRequested = true
        await activateSpeakerIfReady()
        guard generation == talkGeneration, state == .live, talkRequested else {
            await peer.setMicrophoneEnabled(false)
            return
        }
        await peer.setMicrophoneEnabled(true)
        // A release or state change may have raced with the enable above.
        if generation != talkGeneration || state != .live || !talkRequested {
            await peer.setMicrophoneEnabled(false)
        }
    }

    /// Cancels any active Talk press without changing the call state.
    public func cancelTalking() async {
        talkGeneration &+= 1
        talkRequested = false
        await peer.setMicrophoneEnabled(false)
    }

    public func stop() async {
        await finish(.ended)
    }

    // MARK: - Private

    private var isActive: Bool { state == .connecting || state == .live }

    private func receiveLoop() async {
        while isActive {
            let text: String
            do {
                text = try await socket.receive()
            } catch {
                RingDiagnostics.log.info("live socket receive ended: \(RingDiagnostics.describe(error), privacy: .public)")
                if isActive { await fail("Ring closed the live view connection.") }
                return
            }
            guard !text.isEmpty, let message = try? JSONValue.decode(string: text) else {
                if text.isEmpty {
                    RingDiagnostics.log.info("live socket delivered an empty frame")
                    await fail("Ring closed the live view connection.")
                    return
                }
                continue
            }
            RingDiagnostics.log.info("live recv method=\(message["method"]?.stringValue ?? "nil", privacy: .public)")
            await handle(message)
        }
    }

    private func handle(_ message: JSONValue) async {
        let body = message["body"]
        if let id = body?["doorbot_id"]?.intValue, id != doorbotID { return }
        let method = message["method"]?.stringValue ?? ""
        if sessionID == nil, let id = body?["session_id"]?.stringValue {
            sessionID = id
        }
        if let id = body?["session_id"]?.stringValue, id != sessionID { return }
        switch method {
        case "sdp":
            guard let answer = body?["sdp"]?.stringValue, let offer else { return }
            do {
                try await peer.setRemoteAnswer(RingLiveSignalling.normalisedAnswer(answer, offer: offer))
            } catch {
                RingDiagnostics.log.info("live setRemoteAnswer failed: \(RingDiagnostics.describe(error), privacy: .public)")
                await fail("The camera’s stream format isn’t supported.")
                return
            }
            guard await sendSession("activate_session") else {
                await fail("The camera didn’t start the live stream.")
                return
            }
            guard await sendSession("stream_options", ["audio_enabled": .bool(true), "video_enabled": .bool(true)]) else {
                await fail("The camera didn’t start the live stream.")
                return
            }
        case "ice":
            guard let candidate = body?["ice"]?.stringValue, let index = body?["mlineindex"]?.intValue else { return }
            try? await peer.addRemoteCandidate(candidate, mLineIndex: index)
        case "ping":
            await sendSession("pong")
        case "notification":
            if body?["text"]?.stringValue == "camera_connected" {
                cameraConnected = true
                if talkRequested { await activateSpeakerIfReady() }
            }
        case "close":
            if state == .live {
                await finish(.ended)
            } else {
                await fail("Ring ended the live view before it started.")
            }
        default:
            break
        }
    }

    private func activateSpeakerIfReady() async {
        guard cameraConnected, !speakerActivated else { return }
        speakerActivated = true
        if await sendSession("camera_options", ["stealth_mode": .bool(false)]) == false {
            speakerActivated = false
        }
    }

    private func pingLoop() async {
        while isActive {
            try? await Task.sleep(nanoseconds: pingInterval)
            guard isActive, !Task.isCancelled else { return }
            await sendSession("ping")
        }
    }

    private func connectTimeoutWatch() async {
        try? await Task.sleep(nanoseconds: connectTimeout)
        guard !Task.isCancelled, state == .connecting else { return }
        await fail("The camera didn’t answer in time.")
    }

    private func sendCandidate(_ candidate: String, mLineIndex: Int) async throws {
        try await send([
            "method": .string("ice"),
            "dialog_id": .string(dialogID),
            "body": .object([
                "doorbot_id": .number(Double(doorbotID)),
                "ice": .string(candidate),
                "mlineindex": .number(Double(mLineIndex))
            ])
        ])
    }

    @discardableResult
    private func sendSession(_ method: String, _ extra: [String: JSONValue] = [:]) async -> Bool {
        guard let sessionID else { return false }
        var body = extra
        body["doorbot_id"] = .number(Double(doorbotID))
        body["session_id"] = .string(sessionID)
        do {
            try await send(["method": .string(method), "dialog_id": .string(dialogID), "body": .object(body)])
            return true
        } catch {
            RingDiagnostics.log.info("live send \(method, privacy: .public) failed: \(RingDiagnostics.describe(error), privacy: .public)")
            return false
        }
    }

    private func send(_ message: [String: JSONValue]) async throws {
        RingDiagnostics.log.info("live send method=\(message["method"]?.stringValue ?? "nil", privacy: .public)")
        try await socket.send(JSONValue.object(message).encodedString())
    }

    private func fail(_ reason: String) async {
        await finish(.failed(reason))
    }

    /// Bounded, single-flight teardown. The first caller performs cleanup; any
    /// concurrent `stop()` or failure awaits the same task so teardown never
    /// runs twice and never returns before it has finished.
    private func finish(_ terminal: RingLiveViewState) async {
        if let finishTask {
            await finishTask.value
            return
        }
        guard isActive else { return }
        setState(terminal)
        talkGeneration &+= 1
        talkRequested = false
        for task in tasks { task.cancel() }
        tasks = []
        let task = Task { [weak self] () -> Void in
            await self?.performCleanup()
        }
        finishTask = task
        await task.value
    }

    private func performCleanup() async {
        // Silence local audio first, before any network teardown.
        await peer.setMicrophoneEnabled(false)
        try? await send(["method": .string("close"), "reason": .object(["code": .number(0), "text": .string("")])])
        await socket.close()
        await peer.close()
    }

    private func setState(_ newState: RingLiveViewState) {
        RingDiagnostics.log.info("live state=\(String(describing: newState), privacy: .public)")
        state = newState
        onState(newState)
    }
}
