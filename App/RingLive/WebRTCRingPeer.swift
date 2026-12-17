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
        "stun:stun.kinesisvideo.us-west-2.amazonaws.com:443",
        "stun:stun.l.google.com:19302"
    ]

    /// One factory for the app's lifetime. Video is receive-only, so no
    /// encoder factory is created.
    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: nil, decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    private var peerConnection: RTCPeerConnection?
    private let audioTrack: RTCAudioTrack
    private var videoTransceiver: RTCRtpTransceiver?
    private let lock = NSLock()
    private let frameCounter = FrameCountingRenderer()
    private var localCandidateHandler: ((String, Int) -> Void)?
    private var connectionHandler: ((RingPeerConnectionEvent) -> Void)?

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
        (videoTransceiver?.receiver.track as? RTCVideoTrack)?.add(frameCounter)
        self.peerConnection = peerConnection
    }

    func setHandlers(localCandidate: @escaping (String, Int) -> Void, connection: @escaping (RingPeerConnectionEvent) -> Void) {
        lock.lock()
        localCandidateHandler = localCandidate
        connectionHandler = connection
        lock.unlock()
    }

    func attach(_ renderer: RTCVideoRenderer) {
        (videoTransceiver?.receiver.track as? RTCVideoTrack)?.add(renderer)
    }

    func detach(_ renderer: RTCVideoRenderer) {
        (videoTransceiver?.receiver.track as? RTCVideoTrack)?.remove(renderer)
    }

    /// Logs inbound video counters (no media content) so a black picture can
    /// be told apart: nothing received, received but not decoded, or decoded
    /// frames that never reach the screen.
    func logInboundVideoStats() {
        let delivered = frameCounter.snapshot()
        peerConnection?.statistics { report in
            for stats in report.statistics.values where stats.type == "inbound-rtp" && (stats.values["kind"] as? String) == "video" {
                let value: (String) -> String = { key in stats.values[key].map { "\($0)" } ?? "nil" }
                let line = "packets=\(value("packetsReceived")) bytes=\(value("bytesReceived")) framesReceived=\(value("framesReceived")) framesDecoded=\(value("framesDecoded")) keyFrames=\(value("keyFramesDecoded")) size=\(value("frameWidth"))x\(value("frameHeight")) decoder=\(value("decoderImplementation")) delivered=\(delivered.count) deliveredSize=\(delivered.size)"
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
        audioTrack.isEnabled = enabled
    }

    func close() async {
        audioTrack.isEnabled = false
        peerConnection?.close()
        peerConnection = nil
        clearHandlers()
    }

    private func clearHandlers() {
        lock.lock()
        localCandidateHandler = nil
        connectionHandler = nil
        lock.unlock()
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
        case .failed: event = .failed
        case .closed: event = .closed
        default: event = nil
        }
        lock.lock()
        let handler = connectionHandler
        lock.unlock()
        if let event { handler?(event) }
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

    func setSize(_ size: CGSize) {
        lock.lock(); self.size = size; lock.unlock()
    }

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard frame != nil else { return }
        lock.lock(); count += 1; lock.unlock()
    }

    func snapshot() -> (count: Int, size: String) {
        lock.lock(); defer { lock.unlock() }
        return (count, "\(Int(size.width))x\(Int(size.height))")
    }
}
