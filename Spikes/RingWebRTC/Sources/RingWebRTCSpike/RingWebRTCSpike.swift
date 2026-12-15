import Foundation

#if canImport(WebRTC)
@preconcurrency import WebRTC
#endif

public enum RingWebRTCSpikeAvailability {
    public static var isWebRTCImportable: Bool {
        #if canImport(WebRTC)
        return true
        #else
        return false
        #endif
    }
}

#if canImport(WebRTC)

/// String-only codec inventory so the probe can print/assert capabilities without
/// depending on WebRTC objects crossing concurrency boundaries.
public struct RingWebRTCCodecInventory: Sendable, Equatable {
    public var audio: [String]
    public var video: [String]

    public init(audio: [String], video: [String]) {
        self.audio = audio
        self.video = video
    }

    public var hasOpus: Bool {
        audio.contains { $0.hasPrefix("audio/opus") }
    }

    public var hasPCMU: Bool {
        audio.contains { $0.hasPrefix("audio/PCMU") }
    }

    public var hasH264: Bool {
        video.contains { $0.hasPrefix("video/H264") }
    }
}

public enum RingWebRTCSpike {
    /// STUN URLs used by ring-client-api and python-ring-doorbell. The probe can
    /// construct these without opening any network connection.
    public static let ringSTUNURLs = [
        "stun:stun.kinesisvideo.us-east-1.amazonaws.com:443",
        "stun:stun.kinesisvideo.us-east-2.amazonaws.com:443",
        "stun:stun.kinesisvideo.us-west-2.amazonaws.com:443",
        "stun:stun.l.google.com:19302",
        "stun:stun1.l.google.com:19302",
        "stun:stun2.l.google.com:19302",
        "stun:stun3.l.google.com:19302",
        "stun:stun4.l.google.com:19302"
    ]

    /// Compile-level proof that Foundation can construct the ticket POST
    /// transport shape used before opening Ring's signalling socket. A real
    /// integration adds Ring authentication/session state; the spike never
    /// resumes this request.
    public static func makeSignalSocketTicketRequest() -> URLRequest {
        var request = URLRequest(
            url: URL(string: "https://prd-api-us.prd.rings.solutions/api/v1/clap/ticket/request/signalsocket")!
        )
        request.httpMethod = "POST"
        request.setValue("android:com.ringapp", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Constructs Ring's signalling websocket URL without opening it.
    public static func makeSignallingWebSocketURL(ticket: String, clientID: String) -> URL? {
        var components = URLComponents()
        components.scheme = "wss"
        components.host = "api.prod.signalling.ring.devices.a2z.com"
        components.port = 443
        components.path = "/ws"
        components.queryItems = [
            URLQueryItem(name: "api_version", value: "4.0"),
            URLQueryItem(name: "auth_type", value: "ring_solutions"),
            URLQueryItem(name: "client_id", value: "ring_site-\(clientID)"),
            URLQueryItem(name: "token", value: ticket)
        ]
        return components.url
    }

    /// Compile-level proof that iOS 15's `URLSessionWebSocketTask` accepts and
    /// retains the User-Agent header Ring requires. The task is not resumed;
    /// over-the-wire transmission is outside the evidence boundary.
    public static func makeUnstartedSignallingWebSocketTask(
        session: URLSession,
        ticket: String,
        clientID: String
    ) -> URLSessionWebSocketTask? {
        guard let url = makeSignallingWebSocketURL(ticket: ticket, clientID: clientID) else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue("android:com.ringapp", forHTTPHeaderField: "User-Agent")
        return session.webSocketTask(with: request)
    }

    public static func makeICEConfiguration(useRingSTUNServers: Bool) -> RTCConfiguration {
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        configuration.iceTransportPolicy = .all
        // Browser WebRTC defaults to balanced BUNDLE policy. That is closer to
        // the browser clients Ring already accepts than either werift's
        // nonstandard disabled-BUNDLE mode or the stricter max-bundle mode.
        configuration.bundlePolicy = .balanced
        configuration.rtcpMuxPolicy = .require
        configuration.continualGatheringPolicy = .gatherOnce
        if useRingSTUNServers {
            configuration.iceServers = [RTCIceServer(urlStrings: ringSTUNURLs)]
        } else {
            configuration.iceServers = []
        }
        return configuration
    }

    public static func makeFactory() -> RTCPeerConnectionFactory {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
    }

    public static func codecInventory(factory: RTCPeerConnectionFactory) -> RingWebRTCCodecInventory {
        func describe(_ codecs: [RTCRtpCodecCapability]) -> [String] {
            codecs.map { codec in
                var result = codec.mimeType
                if let clockRate = codec.clockRate {
                    result += " \(clockRate)"
                }
                if let channels = codec.numChannels {
                    result += "/\(channels)"
                }
                if !codec.parameters.isEmpty {
                    result += " " + codec.parameters
                        .sorted { $0.key < $1.key }
                        .map { "\($0.key)=\($0.value)" }
                        .joined(separator: ";")
                }
                return result
            }
        }

        return RingWebRTCCodecInventory(
            audio: describe(factory.rtpSenderCapabilities(forKind: kRTCMediaStreamTrackKindAudio).codecs),
            video: describe(factory.rtpReceiverCapabilities(forKind: kRTCMediaStreamTrackKindVideo).codecs)
        )
    }

    public static func makeRingLikePeerConnection(
        useRingSTUNServers: Bool,
        iceCandidateHandler: ((RTCIceCandidate) -> Void)? = nil
    ) -> RingPeerConnectionSurface? {
        let factory = makeFactory()
        let delegate = PeerConnectionDelegateBox()
        delegate.onIceCandidate = iceCandidateHandler
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let peerConnection = factory.peerConnection(
            with: makeICEConfiguration(useRingSTUNServers: useRingSTUNServers),
            constraints: constraints,
            delegate: delegate
        ) else {
            return nil
        }

        // Ring's reference client uses one send/receive audio transceiver and a
        // receive-only video transceiver. Supplying a real local audio track here
        // is the native equivalent of werift's `returnAudioTrack`: once the peer
        // connection is established, WebRTC's audio device module captures and
        // packetizes microphone audio on this track.
        let audioSource = factory.audioSource(with: nil)
        let audioTrack = factory.audioTrack(with: audioSource, trackId: "ring-return-audio")
        let audioInit = RTCRtpTransceiverInit()
        audioInit.direction = .sendRecv
        guard let audioTransceiver = peerConnection.addTransceiver(with: audioTrack, init: audioInit) else {
            peerConnection.close()
            return nil
        }

        let videoInit = RTCRtpTransceiverInit()
        videoInit.direction = .recvOnly
        guard let videoTransceiver = peerConnection.addTransceiver(of: .video, init: videoInit) else {
            peerConnection.close()
            return nil
        }

        return RingPeerConnectionSurface(
            factory: factory,
            peerConnection: peerConnection,
            delegateBox: delegate,
            audioTrack: audioTrack,
            audioTransceiver: audioTransceiver,
            videoTransceiver: videoTransceiver
        )
    }

    #if os(iOS)
    /// Compile-level proof that the iOS audio-session controls needed for a
    /// voice-chat style duplex call exist in the framework. A production
    /// implementation must still request microphone permission and handle
    /// interruptions/route changes.
    public static func configureAudioSessionForTwoWayTalk() throws {
        let audioSession = RTCAudioSession.sharedInstance()
        audioSession.lockForConfiguration()
        defer { audioSession.unlockForConfiguration() }
        try audioSession.setCategory(
            .playAndRecord,
            mode: .voiceChat,
            options: [.allowBluetoothHFP, .defaultToSpeaker]
        )
        try audioSession.setPreferredSampleRate(48_000)
        try audioSession.setActive(true)
    }

    /// Compile-level proof that the binary includes the Metal-backed renderer
    /// suitable for an iOS 15 UIKit/SwiftUI bridge. The spike does not put this
    /// view on screen.
    @MainActor
    public static func makeMetalVideoViewForRendering() -> RTCMTLVideoView {
        RTCMTLVideoView(frame: CGRect.zero)
    }
    #endif
}

fileprivate final class PeerConnectionDelegateBox: NSObject, RTCPeerConnectionDelegate, @unchecked Sendable {
    var onIceCandidate: ((RTCIceCandidate) -> Void)?

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        onIceCandidate?(candidate)
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

/// Owns the peer connection delegate and the exact objects needed by the Ring
/// signalling shape. This is deliberately small: it is a compile/link spike,
/// not the proposed production architecture.
public final class RingPeerConnectionSurface: @unchecked Sendable {
    public let factory: RTCPeerConnectionFactory
    public let peerConnection: RTCPeerConnection
    public let audioTrack: RTCAudioTrack
    public let audioTransceiver: RTCRtpTransceiver
    public let videoTransceiver: RTCRtpTransceiver

    // Retained because RTCPeerConnection only uses its delegate weakly on some
    // WebRTC versions and because delegate callbacks carry local ICE candidates.
    private let delegateBox: PeerConnectionDelegateBox

    fileprivate init(
        factory: RTCPeerConnectionFactory,
        peerConnection: RTCPeerConnection,
        delegateBox: PeerConnectionDelegateBox,
        audioTrack: RTCAudioTrack,
        audioTransceiver: RTCRtpTransceiver,
        videoTransceiver: RTCRtpTransceiver
    ) {
        self.factory = factory
        self.peerConnection = peerConnection
        self.delegateBox = delegateBox
        self.audioTrack = audioTrack
        self.audioTransceiver = audioTransceiver
        self.videoTransceiver = videoTransceiver
    }

    public func createOfferSDP() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            peerConnection.offer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { sdp, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let sdp {
                    continuation.resume(returning: sdp.sdp)
                } else {
                    continuation.resume(throwing: RingWebRTCSpikeError.missingSessionDescription)
                }
            }
        }
    }

    public func setLocalOfferSDP(_ sdp: String) async throws {
        let description = RTCSessionDescription(type: .offer, sdp: sdp)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            peerConnection.setLocalDescription(description) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    public func setRemoteAnswerSDP(_ sdp: String) async throws {
        let description = RTCSessionDescription(type: .answer, sdp: sdp)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            peerConnection.setRemoteDescription(description) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    public func addRemoteICECandidate(_ candidate: String, sdpMLineIndex: Int32, sdpMid: String?) async throws {
        let iceCandidate = RTCIceCandidate(sdp: candidate, sdpMLineIndex: sdpMLineIndex, sdpMid: sdpMid)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            peerConnection.add(iceCandidate) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    public func attachRendererToRemoteVideoTrack(_ renderer: any RTCVideoRenderer) -> Bool {
        guard let videoTrack = videoTransceiver.receiver.track as? RTCVideoTrack else {
            return false
        }
        videoTrack.add(renderer)
        return true
    }

    public func close() {
        peerConnection.close()
    }
}

public enum RingWebRTCSpikeError: Error, Sendable {
    case missingSessionDescription
}

/// Minimal renderer implementation proving that decoded remote frames can be
/// handed to app code on iOS. A production UI would bridge this into Metal or a
/// CoreAnimation layer; the spike intentionally performs no rendering work.
public final class RingVideoRendererProof: NSObject, RTCVideoRenderer {
    public private(set) var receivedFrameCount = 0
    public private(set) var lastSize = CGSize.zero

    public func setSize(_ size: CGSize) {
        lastSize = size
    }

    public func renderFrame(_ frame: RTCVideoFrame?) {
        if frame != nil {
            receivedFrameCount += 1
        }
    }
}

#endif
