import Foundation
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

@Test("Ring signalling ticket and websocket request shapes compile without networking")
func signallingRequestShapesCompile() throws {
    let ticketRequest = RingWebRTCSpike.makeSignalSocketTicketRequest()
    try #require(ticketRequest.httpMethod == "POST")
    try #require(ticketRequest.url?.absoluteString == "https://prd-api-us.prd.rings.solutions/api/v1/clap/ticket/request/signalsocket")
    try #require(ticketRequest.value(forHTTPHeaderField: "User-Agent") == "android:com.ringapp")

    let websocketURL = try #require(
        RingWebRTCSpike.makeSignallingWebSocketURL(
            ticket: "ticket value",
            clientID: "00000000-0000-0000-0000-000000000001"
        )
    )
    let components = try #require(URLComponents(url: websocketURL, resolvingAgainstBaseURL: false))
    try #require(components.scheme == "wss")
    try #require(components.host == "api.prod.signalling.ring.devices.a2z.com")
    try #require(components.port == 443)
    try #require(components.path == "/ws")
    let query = Dictionary(
        uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") }
    )
    try #require(query["api_version"] == "4.0")
    try #require(query["auth_type"] == "ring_solutions")
    try #require(query["client_id"] == "ring_site-00000000-0000-0000-0000-000000000001")
    try #require(query["token"] == "ticket value")

    let task = try #require(
        RingWebRTCSpike.makeUnstartedSignallingWebSocketTask(
            session: .shared,
            ticket: "ticket value",
            clientID: "00000000-0000-0000-0000-000000000001"
        )
    )
    try #require(task.originalRequest?.value(forHTTPHeaderField: "User-Agent") == "android:com.ringapp")
    task.cancel()
}
