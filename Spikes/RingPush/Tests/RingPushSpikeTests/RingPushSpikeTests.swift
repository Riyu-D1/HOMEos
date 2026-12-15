import Foundation
import Testing
import RingPushSpike

@Test("legacy Web Push aesgcm vector decrypts with CryptoKit")
func webPushVectorDecrypts() throws {
    let decrypted = try RingPushTestVectors.decryptReferenceCiphertext()
    let expected = try RingPushTestVectors.referencePlaintext()
    try #require(decrypted == expected)
    try #require(String(data: decrypted, encoding: .utf8)?.contains("com.ring.pn.live-event.motion") == true)
}

@Test("MCS protobuf wire subset round-trips required message shapes")
func mcsWireSubsetRoundTrips() throws {
    var responseWriter = ProtoWriter()
    responseWriter.writeFixed64Field(7, 42)
    responseWriter.writeFixed64Field(8, 99)
    let credentials = try FCMMCSWire.decodeAndroidCheckinResponse(responseWriter.data)
    try #require(credentials.androidID == 42)
    try #require(credentials.securityToken == 99)

    let payload = FCMMCSWire.encodeLoginRequest(
        credentials: credentials,
        chromeVersion: "94.0.4606.51",
        heartbeatIntervalMilliseconds: 300_000
    )
    let frame = FCMMCSWire.frame(tag: .loginRequest, payload: payload, includeVersion: true)
    let metadata = try FCMMCSWire.decodeFramedPayloadMetadata(frame, includesVersion: true)
    try #require(metadata.tag == MCSMessageTag.loginRequest.rawValue)
    try #require(metadata.payloadLength == payload.count)

    let appData = ["crypto-key": "dh=abc", "encryption": "salt=def"]
    let stanza = FCMMCSWire.encodeDataMessageStanzaForTesting(
        appData: appData,
        persistentID: "pid",
        rawData: Data([9, 8, 7])
    )
    let decoded = try FCMMCSWire.decodeDataMessageStanza(stanza)
    try #require(decoded.appData == appData)
    try #require(decoded.persistentID == "pid")
    try #require(decoded.rawData == Data([9, 8, 7]))
}
