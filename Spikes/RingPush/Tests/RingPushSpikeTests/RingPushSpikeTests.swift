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

@Test("Ring Web Push headers are parsed by name regardless of parameter order")
func webPushHeadersBuildKeysAndDecrypt() throws {
    let receiverPrivate = RingPushTestVectors.receiverPrivateX963B64URL
    let receiverPublic = RingPushTestVectors.receiverPublicB64URL
    let authSecret = RingPushTestVectors.authSecretB64URL
    let senderPublic = RingPushTestVectors.senderPublicB64URL
    let salt = RingPushTestVectors.saltB64URL

    let dhFirst = "dh=\(senderPublic); p256ecdsa=throwaway-signature"
    let dhSecond = "p256ecdsa=throwaway-signature; dh=\(senderPublic)"
    let encryption = "salt=\(salt)"
    let keysFirst = try WebPushAesGcm.keys(
        receiverPrivateX963B64URL: receiverPrivate,
        receiverPublicX963B64URL: receiverPublic,
        authSecretB64URL: authSecret,
        cryptoKeyHeader: dhFirst,
        encryptionHeader: encryption
    )
    let keysSecond = try WebPushAesGcm.keys(
        receiverPrivateX963B64URL: receiverPrivate,
        receiverPublicX963B64URL: receiverPublic,
        authSecretB64URL: authSecret,
        cryptoKeyHeader: dhSecond,
        encryptionHeader: encryption
    )

    try #require(keysFirst.senderPublicX963 == keysSecond.senderPublicX963)
    try #require(keysFirst.senderPublicX963.count == 65)
    try #require(keysFirst.salt.count == 16)
    let decrypted = try WebPushAesGcm.decrypt(
        Base64URL.decode(RingPushTestVectors.ciphertextB64URL),
        keys: keysFirst
    )
    let expected = try RingPushTestVectors.referencePlaintext()
    try #require(decrypted == expected)
    #expect(WebPushAesGcm.headerParameter(named: "dh", in: dhSecond) == senderPublic)
    #expect(WebPushAesGcm.headerParameter(named: "missing", in: dhSecond) == nil)
}

@Test("legacy Web Push aesgcm multi-record vector decrypts across record nonces")
func webPushMultiRecordVectorDecrypts() throws {
    let ciphertext = try Base64URL.decode(RingPushTestVectors.multiCiphertextB64URL)
    try #require(ciphertext.count == 634)
    try #require(ciphertext.count % (RingPushTestVectors.multiRecordSize + 16) == 74)

    let decrypted = try RingPushTestVectors.decryptMultiRecordCiphertext()
    let expected = try RingPushTestVectors.multiRecordPlaintext()
    try #require(decrypted == expected)
    try #require(decrypted.count == 490)
    try #require(String(data: decrypted, encoding: .utf8)?.contains("multi-record-synthetic") == true)
}

@Test("legacy Web Push aesgcm exact-stride input is rejected as truncated")
func webPushExactStrideInputIsRejected() throws {
    let ciphertext = try Base64URL.decode(RingPushTestVectors.multiCiphertextB64URL)
    let exactStridePrefix = Data(ciphertext.prefix(7 * (RingPushTestVectors.multiRecordSize + 16)))
    try #require(exactStridePrefix.count == 560)

    #expect(throws: RingPushSpikeError.truncatedWebPushMessage) {
        try WebPushAesGcm.decrypt(
            exactStridePrefix,
            keys: RingPushTestVectors.multiRecordWebPushKeys(),
            recordSize: RingPushTestVectors.multiRecordSize
        )
    }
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
        loginIDStyle: .chromePrefixedVersion,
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

@Test("Android checkin bytes match both upstream reference shapes")
func androidCheckinMatchesGeneratedProtobufGoldens() throws {
    // Goldens generated independently with the actual @eneris/push-receiver
    // 4.4.0 protobufjs dist artifact and Python protobuf using the
    // firebase-messaging proto schemas. They are intentionally different:
    // the JavaScript client explicitly emits empty/default optional fields,
    // uses PLATFORM_MAC, Europe/Prague and fragment 0; the Python client uses
    // PLATFORM_LINUX and omits unassigned optional fields, including fragment.
    let javaScriptExpected = "1a002220100032003a004200480060036a120802120c39342e302e343630362e353118012a00320038004200620d4575726f70652f5072616775657003a00100aa0100b00100"
    let pythonExpected = "221660036a120803120c39342e302e343630362e353118017003b00100"

    let javaScriptEncoded = FCMMCSWire.encodeAndroidCheckinRequest(
        chromeVersion: "94.0.4606.51",
        shape: .enerisPushReceiverJavaScript
    )
    let pythonEncoded = FCMMCSWire.encodeAndroidCheckinRequest(
        chromeVersion: "94.0.4606.51",
        shape: .firebaseMessagingPython
    )
    try #require(hexString(javaScriptEncoded) == javaScriptExpected)
    try #require(hexString(pythonEncoded) == pythonExpected)
}

@Test("MCS login bytes match generated-protobuf serializations including use_rmq2")
func loginMatchesGeneratedProtobufGoldens() throws {
    // Goldens generated independently with the actual @eneris/push-receiver
    // 4.4.0 protobufjs dist artifact and Python protobuf. Bytes 60 00 encode
    // adaptive_heartbeat=false (field 12); 70 01 encodes use_rmq2=true
    // (field 14). For the same heartbeat interval and persistent IDs, the
    // encoded payloads differ in whether field 1 carries the Chrome-version
    // string bare or with a `chrome-` prefix.
    let javaScriptExpected = "0a136368726f6d652d39342e302e343630362e3531120f6d63732e616e64726f69642e636f6d1a023432220234322a023939320a616e64726f69642d3261420b0a066e65775f7663120131520c616c72656164792d7365656e60006a080a00100118e0a7127001800102880101"
    let pythonExpected = "0a0c39342e302e343630362e3531120f6d63732e616e64726f69642e636f6d1a023432220234322a023939320a616e64726f69642d3261420b0a066e65775f7663120131520c616c72656164792d7365656e60006a080a00100118e0a7127001800102880101"

    let credentials = AndroidCheckinCredentials(androidID: 42, securityToken: 99)
    let javaScriptEncoded = FCMMCSWire.encodeLoginRequest(
        credentials: credentials,
        chromeVersion: "94.0.4606.51",
        loginIDStyle: .chromePrefixedVersion,
        heartbeatIntervalMilliseconds: 300_000,
        receivedPersistentIDs: ["already-seen"]
    )
    let pythonEncoded = FCMMCSWire.encodeLoginRequest(
        credentials: credentials,
        chromeVersion: "94.0.4606.51",
        loginIDStyle: .bareVersion,
        heartbeatIntervalMilliseconds: 300_000,
        receivedPersistentIDs: ["already-seen"]
    )
    try #require(hexString(javaScriptEncoded) == javaScriptExpected)
    try #require(hexString(pythonEncoded) == pythonExpected)
}
