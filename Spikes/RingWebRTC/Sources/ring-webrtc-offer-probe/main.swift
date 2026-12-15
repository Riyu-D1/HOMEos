import Foundation
import RingWebRTCSpike

#if canImport(WebRTC)
@preconcurrency import WebRTC

func printCheck(_ name: String, _ passed: Bool) {
    print("CHECK \(name): \(passed ? "PASS" : "FAIL")")
}

@main
struct RingWebRTCOfferProbeMain {
    static func main() async {
        guard RingWebRTCSpikeAvailability.isWebRTCImportable else {
            print("WebRTC unavailable")
            exit(1)
        }

        let factory = RingWebRTCSpike.makeFactory()
        let inventory = RingWebRTCSpike.codecInventory(factory: factory)
        print("AUDIO_CAPABILITIES")
        inventory.audio.forEach { print($0) }
        print("VIDEO_CAPABILITIES")
        inventory.video.forEach { print($0) }

        printCheck("opus-capability", inventory.hasOpus)
        printCheck("pcmu-capability", inventory.hasPCMU)
        printCheck("h264-capability", inventory.hasH264)

        guard let surface = RingWebRTCSpike.makeRingLikePeerConnection(useRingSTUNServers: false) else {
            print("CHECK peer-connection-create: FAIL")
            exit(1)
        }
        print("CHECK peer-connection-create: PASS")
        printCheck("audio-transceiver-sendrecv", surface.audioTransceiver.direction == .sendRecv)
        printCheck("video-transceiver-recvonly", surface.videoTransceiver.direction == .recvOnly)
        printCheck("local-audio-track-present", surface.audioTrack.kind == kRTCMediaStreamTrackKindAudio)

        let renderer = RingVideoRendererProof()
        printCheck("remote-video-renderer-attach-compile", surface.attachRendererToRemoteVideoTrack(renderer))

        do {
            let offer = try await surface.createOfferSDP()
            try await surface.setLocalOfferSDP(offer)
            let localSDP = surface.peerConnection.localDescription?.sdp ?? offer

            print("SDP_EVIDENCE_BEGIN")
            for line in localSDP.components(separatedBy: .newlines) {
                if line.hasPrefix("m=")
                    || line.hasPrefix("a=group:")
                    || line.hasPrefix("a=mid:")
                    || line.hasPrefix("a=sendrecv")
                    || line.hasPrefix("a=recvonly")
                    || line.hasPrefix("a=rtcp-mux")
                    || line.hasPrefix("a=setup:")
                    || line.hasPrefix("a=fingerprint:")
                    || line.hasPrefix("a=ice-ufrag:")
                    || line.contains("opus/48000")
                    || line.contains("PCMU/8000")
                    || line.contains("H264/90000") {
                    print(line)
                }
            }
            print("SDP_EVIDENCE_END")

            let audioSection = localSDP.components(separatedBy: "m=video").first ?? ""
            let videoSection = "m=video" + (localSDP.components(separatedBy: "m=video").dropFirst().first ?? "")
            printCheck("offer-has-dtls-fingerprint", localSDP.contains("a=fingerprint:sha-256"))
            printCheck("offer-has-ice-credentials", localSDP.contains("a=ice-ufrag:") && localSDP.contains("a=ice-pwd:"))
            printCheck("offer-audio-sendrecv", audioSection.contains("a=sendrecv"))
            printCheck("offer-video-recvonly", videoSection.contains("a=recvonly"))
            printCheck("offer-audio-opus", audioSection.contains("opus/48000"))
            printCheck("offer-audio-pcmu", audioSection.contains("PCMU/8000"))
            printCheck("offer-video-h264", videoSection.contains("H264/90000"))
            printCheck("offer-rtcp-mux", localSDP.contains("a=rtcp-mux"))

            let allPassed = inventory.hasOpus
                && inventory.hasPCMU
                && inventory.hasH264
                && surface.audioTransceiver.direction == .sendRecv
                && surface.videoTransceiver.direction == .recvOnly
                && localSDP.contains("a=fingerprint:sha-256")
                && localSDP.contains("a=ice-ufrag:")
                && audioSection.contains("a=sendrecv")
                && videoSection.contains("a=recvonly")
                && audioSection.contains("opus/48000")
                && audioSection.contains("PCMU/8000")
                && videoSection.contains("H264/90000")
                && localSDP.contains("a=rtcp-mux")
            print("RING_WEBRTC_OFFER_PROBE: \(allPassed ? "PASS" : "FAIL")")
            surface.close()
            exit(allPassed ? 0 : 1)
        } catch {
            print("RING_WEBRTC_OFFER_PROBE: ERROR \(error.localizedDescription)")
            surface.close()
            exit(1)
        }
    }
}
#endif
