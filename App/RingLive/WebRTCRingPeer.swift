import Foundation
import HomeCore
import WebRTC

/// The single WebRTC peer for a Ring live-view call: one `sendrecv` audio
/// transceiver backed by the microphone (muted until push-to-talk) and one
/// `recvonly` H.264 video transceiver, matching ring-client-api's peer shape.
final class WebRTCRingPeer: NSObject, RingLivePeer, RTCPeerConnectionDelegate, @unchecked Sendable {
    /// Ring-relevant STUN servers (docs/research-notes/ring-webrtc.md §3.3).
    private static let stunURLs = [
        "stun:stun.kinesisvideo.us-east-1.amazonaws.com:443",
        "stun:stun.kinesisvideo.us-east-2.amazonaws.com:443",
        "stun:stun.kinesisvideo.us-west-2.amazonaws.com:443"
    ]

    /// One factory for the app's lifetime. The encoder factory is required even
    /// though HOMEos never sends video: WebRTC builds the offer's video codec
    /// list from it. A nil encoder advertises no H.264, so Ring can complete
    /// ICE and keep-alives while the picture stays black.
    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
    }()

    private var peerConnection: RTCPeerConnection?
    private let audioTrack: RTCAudioTrack
    private var videoTransceiver: RTCRtpTransceiver?
    private let lock = NSLock()
    private let frameCounter = FrameCountingRenderer()
    private var renderers: [RTCVideoRenderer] = []
    private var localCandidateHandler: ((String, Int) -> Void)?
    private var connectionHandler: ((RingPeerConnectionEvent) -> Void)?
    private var isClosed = false

    override init() {
        audioTrack = Self.factory.audioTrack(with: Self.factory.audioSource(with: nil), trackId: "ring-return-audio")
        audioTrack.isEnabled = false
        super.init()
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        configuration.bundlePolicy = .balanced
        configuration.rtcpMuxPolicy = .require
        configuration.continualGatheringPolicy = .gatherOnce
        configuration.iceServers = [RTCIceServer(urlStrings: Self.stunURLs)]
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let peerConnection = Self.factory.peerConnection(with: configuration, constraints: constraints, delegate: self) else { return }
        let audioInit = RTCRtpTransceiverInit()
        audioInit.direction = .sendRecv
        let videoInit = RTCRtpTransceiverInit()
        videoInit.direction = .recvOnly
        _ = peerConnection.addTransceiver(with: audioTrack, init: audioInit)
        videoTransceiver = peerConnection.addTransceiver(of: .video, init: videoInit)
        preferRingH264(on: videoTransceiver)
        (videoTransceiver?.receiver.track as? RTCVideoTrack)?.add(frameCounter)
        self.peerConnection = peerConnection
    }

    /// Ring sends H.264 High profile (`profile-level-id=640029`). Prefer every
    /// H.264 receiver codec, with that profile first when the factory lists it.
    private func preferRingH264(on transceiver: RTCRtpTransceiver?) {
        guard let transceiver else { return }
        let codecs = Self.factory.rtpReceiverCapabilities(forKind: kRTCMediaStreamTrackKindVideo).codecs
        let h264 = codecs.filter { $0.name.caseInsensitiveCompare("H264") == .orderedSame }
        guard !h264.isEmpty else {
            RingDiagnostics.log.info("live h264 codec missing from receiver capabilities")
            return
        }
        let ordered = h264.sorted { lhs, rhs in
            (lhs.parameters["profile-level-id"] == "640029") && rhs.parameters["profile-level-id"] != "640029"
        }
        // The NSError overload is not usable from Swift in this WebRTC build
        // (the error argument imports as `()`). The one-argument call is the
        // same preference write.
        transceiver.setCodecPreferences(ordered)
    }

    func setHandlers(localCandidate: @escaping (String, Int) -> Void, connection: @escaping (RingPeerConnectionEvent) -> Void) {
        lock.lock()
        localCandidateHandler = localCandidate
        connectionHandler = connection
        lock.unlock()
    }

    func attach(_ renderer: RTCVideoRenderer) {
        lock.lock()
        let closed = isClosed
        if !closed, !renderers.contains(where: { $0 === renderer }) {
            renderers.append(renderer)
        }
        let track = videoTransceiver?.receiver.track as? RTCVideoTrack
        lock.unlock()
        guard !closed else { return }
        bind(renderer, to: track)
    }

    func detach(_ renderer: RTCVideoRenderer) {
        lock.lock()
        renderers.removeAll { $0 === renderer }
        let track = videoTransceiver?.receiver.track as? RTCVideoTrack
        lock.unlock()
        track?.remove(renderer)
    }

    /// The receiver track created with the transceiver can be replaced once
    /// Ring starts sending. Re-bind every renderer, including the frame counter.
    /// Callers may arrive from WebRTC delegate threads, so both the renderer
    /// list and the current track are read under the lock and binding happens
    /// outside it.
    private func bindRenderersToCurrentTrack() {
        lock.lock()
        let track = videoTransceiver?.receiver.track as? RTCVideoTrack
        let currentRenderers = renderers
        lock.unlock()
        bind(frameCounter, to: track)
        for renderer in currentRenderers {
            bind(renderer, to: track)
        }
    }

    private func bind(_ renderer: RTCVideoRenderer, to track: RTCVideoTrack?) {
        guard let track else { return }
        track.remove(renderer)
        track.add(renderer)
    }

    /// Logs inbound video counters (no media content) so a black picture can
    /// be told apart: nothing received, received but not decoded, or decoded
    /// frames that never reach the screen.
    func deliveredFrameCount() -> Int {
        frameCounter.snapshot().count
    }

    /// Wall-clock time of the most recent decoded frame, used to detect a
    /// frozen picture after the first frame arrived.
    func lastDeliveredFrameDate() -> Date? {
        frameCounter.snapshot().lastFrameAt
    }

    func rebindRenderers() {
        bindRenderersToCurrentTrack()
    }

    func logInboundVideoStats() {
        let delivered = frameCounter.snapshot()
        peerConnection?.statistics { report in
            for stats in report.statistics.values where stats.type == "inbound-rtp" && (stats.values["kind"] as? String) == "video" {
                let value: (String) -> String = { key in stats.values[key].map { "\($0)" } ?? "nil" }
                let line = "packets=\(value("packetsReceived")) bytes=\(value("bytesReceived")) framesReceived=\(value("framesReceived")) framesDecoded=\(value("framesDecoded")) keyFrames=\(value("keyFramesDecoded")) size=\(value("frameWidth"))x\(value("frameHeight")) decoder=\(value("decoderImplementation")) delivered=\(delivered.count) deliveredSize=\(delivered.size) buffer=\(delivered.buffer)"
                RingDiagnostics.log.info("live video \(line, privacy: .public)")
            }
        }
    }

    // MARK: RingLivePeer

    func createOffer() async throws -> String {
        guard let peerConnection else { throw RingLivePeerError.unavailable }
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let offer: RTCSessionDescription = try await withCheckedThrowingContinuation { continuation in
            peerConnection.offer(for: constraints) { sdp, error in
                if let sdp { continuation.resume(returning: sdp) } else { continuation.resume(throwing: error ?? RingLivePeerError.unavailable) }
            }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            peerConnection.setLocalDescription(offer) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        return offer.sdp
    }

    func setRemoteAnswer(_ sdp: String) async throws {
        guard let peerConnection else { throw RingLivePeerError.unavailable }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            peerConnection.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp)) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    func addRemoteCandidate(_ candidate: String, mLineIndex: Int) async throws {
        guard let peerConnection else { throw RingLivePeerError.unavailable }
        let iceCandidate = RTCIceCandidate(sdp: candidate, sdpMLineIndex: Int32(mLineIndex), sdpMid: nil)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            peerConnection.add(iceCandidate) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    func setMicrophoneEnabled(_ enabled: Bool) async {
        lock.lock()
        let closed = isClosed
        lock.unlock()
        audioTrack.isEnabled = closed ? false : enabled
    }

    /// Idempotent teardown: local audio is silenced first, the peer is closed
    /// once, and every handler/renderer reference is released.
    func close() async {
        audioTrack.isEnabled = false
        lock.lock()
        let alreadyClosed = isClosed
        let connection = peerConnection
        peerConnection = nil
        localCandidateHandler = nil
        connectionHandler = nil
        let track = videoTransceiver?.receiver.track as? RTCVideoTrack
        let currentRenderers = renderers
        renderers = []
        isClosed = true
        lock.unlock()
        track?.remove(frameCounter)
        for renderer in currentRenderers {
            track?.remove(renderer)
        }
        if !alreadyClosed {
            connection?.close()
        }
    }

    // MARK: RTCPeerConnectionDelegate

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        lock.lock()
        let handler = localCandidateHandler
        lock.unlock()
        // `candidate.sdp` keeps the `candidate:` prefix Ring expects.
        handler?(candidate.sdp, Int(candidate.sdpMLineIndex))
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        RingDiagnostics.log.info("live ice=\(newState.rawValue, privacy: .public)")
        let event: RingPeerConnectionEvent?
        switch newState {
        case .connected, .completed: event = .connected
        // `.disconnected` is often a brief Wi-Fi blip that recovers to
        // `.connected`. Only a terminal ICE failure ends the call.
        case .failed: event = .failed
        case .closed: event = .closed
        default: event = nil
        }
        lock.lock()
        let handler = connectionHandler
        lock.unlock()
        if let event { handler?(event) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {
        guard transceiver.mediaType == .video else { return }
        bindRenderersToCurrentTrack()
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

enum RingLivePeerError: Error {
    case unavailable
}

/// Counts decoded frames handed to renderers, without keeping any pixels.
private final class FrameCountingRenderer: NSObject, RTCVideoRenderer, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var size = CGSize.zero
    private var buffer = "none"
    private var lastFrameAt: Date?

    func setSize(_ size: CGSize) {
        lock.lock(); self.size = size; lock.unlock()
    }

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }
        let kind = frame.buffer is RTCCVPixelBuffer ? "cvpixel" : "other"
        lock.lock()
        count += 1
        buffer = kind
        lastFrameAt = Date()
        lock.unlock()
    }

    func snapshot() -> (count: Int, size: String, buffer: String, lastFrameAt: Date?) {
        lock.lock(); defer { lock.unlock() }
        return (count, "\(Int(size.width))x\(Int(size.height))", buffer, lastFrameAt)
    }
}
