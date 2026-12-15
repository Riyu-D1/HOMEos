import Testing
import RingWebRTCSpike

@Test("WebRTC codec inventory includes Ring-compatible audio and H.264 video")
func codecInventoryIncludesRingCodecs() throws {
    try #require(RingWebRTCSpikeAvailability.isWebRTCImportable)
    let factory = RingWebRTCSpike.makeFactory()
    let inventory = RingWebRTCSpike.codecInventory(factory: factory)
    try #require(inventory.hasOpus)
    try #require(inventory.hasPCMU)
    try #require(inventory.hasH264)
}

@Test("Ring-shaped offer contains sendrecv audio, recvonly video, Opus, PCMU and H.264")
func ringShapedOfferContainsRequiredMedia() async throws {
    try #require(RingWebRTCSpikeAvailability.isWebRTCImportable)
    let surface = try #require(RingWebRTCSpike.makeRingLikePeerConnection(useRingSTUNServers: false))
    defer { surface.close() }

    let offer = try await surface.createOfferSDP()
    try await surface.setLocalOfferSDP(offer)
    try #require(offer.contains("a=sendrecv"))
    try #require(offer.contains("a=recvonly"))
    try #require(offer.contains("opus/48000"))
    try #require(offer.contains("PCMU/8000"))
    try #require(offer.contains("H264/90000"))
    try #require(offer.contains("a=fingerprint:sha-256"))
    try #require(offer.contains("a=ice-ufrag:"))
}
