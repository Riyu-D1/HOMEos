import Foundation
import Testing
import RingPushSpike

private func hexString(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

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

@Test("Android checkin bytes match generated-protobuf serialization")
func androidCheckinMatchesGeneratedProtobufGolden() throws {
    // Golden generated independently with protoc/Python protobuf from the
    // firebase-messaging 0.4.4 checkin.proto/android_checkin.proto schemas.
    // The message sets PLATFORM_LINUX, stable channel, DEVICE_CHROME_BROWSER,
    // checkin version 3, fragment 0 and user serial number 0.
    let expected = "221660036a120803120c39342e302e343630362e353118017003a00100b00100"
    let encoded = FCMMCSWire.encodeAndroidCheckinRequest(chromeVersion: "94.0.4606.51")
    try #require(hexString(encoded) == expected)
}

@Test("MCS login bytes match generated-protobuf serialization including use_rmq2")
func loginMatchesGeneratedProtobufGolden() throws {
    // Golden generated independently with protoc/Python protobuf from the
    // firebase-messaging 0.4.4 mcs.proto schema. Bytes 60 00 encode
    // adaptive_heartbeat=false (field 12); 70 01 encodes use_rmq2=true
    // (field 14), matching both reference implementations.
    let expected = "0a136368726f6d652d39342e302e343630362e3531120f6d63732e616e64726f69642e636f6d1a023432220234322a023939320a616e64726f69642d3261420b0a066e65775f7663120131520c616c72656164792d7365656e60006a080a00100118e0a7127001800102880101"
    let encoded = FCMMCSWire.encodeLoginRequest(
        credentials: AndroidCheckinCredentials(androidID: 42, securityToken: 99),
        chromeVersion: "94.0.4606.51",
        heartbeatIntervalMilliseconds: 300_000,
        receivedPersistentIDs: ["already-seen"]
    )
    try #require(hexString(encoded) == expected)
}
