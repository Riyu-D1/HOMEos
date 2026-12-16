import Foundation
import RingPushSpike

func printCheck(_ name: String, _ passed: Bool) {
    print("CHECK \(name): \(passed ? "PASS" : "FAIL")")
}

@main
struct RingPushProbeMain {
    static func main() async {
        var passed = true
        func require(_ name: String, _ expression: @autoclosure () -> Bool) {
            let result = expression()
            printCheck(name, result)
            passed = passed && result
        }

        do {
            let decrypted = try RingPushTestVectors.decryptReferenceCiphertext()
            let plaintext = try RingPushTestVectors.referencePlaintext()
            require("webpush-aesgcm-decrypt", decrypted == plaintext)
            if let text = String(data: decrypted, encoding: .utf8) {
                print("DECRYPTED_REFERENCE_JSON_PREFIX=\(text.prefix(180))")
            }

            let headerKeys = try WebPushAesGcm.keys(
                receiverPrivateX963B64URL: RingPushTestVectors.receiverPrivateX963B64URL,
                receiverPublicX963B64URL: RingPushTestVectors.receiverPublicB64URL,
                authSecretB64URL: RingPushTestVectors.authSecretB64URL,
                cryptoKeyHeader: "p256ecdsa=throwaway-signature; dh=\(RingPushTestVectors.senderPublicB64URL)",
                encryptionHeader: "salt=\(RingPushTestVectors.saltB64URL)"
            )
            let headerDecrypted = try WebPushAesGcm.decrypt(
                Base64URL.decode(RingPushTestVectors.ciphertextB64URL),
                keys: headerKeys
            )
            require("webpush-header-parameter-decrypt", headerDecrypted == plaintext)

            let multiDecrypted = try RingPushTestVectors.decryptMultiRecordCiphertext()
            let multiPlaintext = try RingPushTestVectors.multiRecordPlaintext()
            require("webpush-aesgcm-multirecord-decrypt", multiDecrypted == multiPlaintext)

            let javaScriptCheckin = FCMMCSWire.encodeAndroidCheckinRequest(
                chromeVersion: "94.0.4606.51",
                shape: .enerisPushReceiverJavaScript
            )
            let pythonCheckin = FCMMCSWire.encodeAndroidCheckinRequest(
                chromeVersion: "94.0.4606.51",
                shape: .firebaseMessagingPython
            )
            let javaScriptCheckinFields = try ProtoReader.parse(javaScriptCheckin)
            let pythonCheckinFields = try ProtoReader.parse(pythonCheckin)
            require(
                "android-checkin-protobuf-shapes",
                javaScriptCheckinFields.firstLengthDelimited(4) != nil
                    && javaScriptCheckinFields.firstVarint(14) == 3
                    && javaScriptCheckinFields.firstString(12) == "Europe/Prague"
                    && pythonCheckinFields.firstLengthDelimited(4) != nil
                    && pythonCheckinFields.firstVarint(14) == 3
                    && pythonCheckinFields.firstString(12) == nil
            )

            var responseWriter = ProtoWriter()
            responseWriter.writeFixed64Field(7, 0x1234_5678_9abc_def0)
            responseWriter.writeFixed64Field(8, 0x0fed_cba9_8765_4321)
            let credentials = try FCMMCSWire.decodeAndroidCheckinResponse(responseWriter.data)
            require("android-checkin-response-decode", credentials.androidID == 0x1234_5678_9abc_def0 && credentials.securityToken == 0x0fed_cba9_8765_4321)

            let loginPayload = FCMMCSWire.encodeLoginRequest(
                credentials: credentials,
                chromeVersion: "94.0.4606.51",
                loginIDStyle: .chromePrefixedVersion,
                heartbeatIntervalMilliseconds: 300_000,
                receivedPersistentIDs: ["already-seen"]
            )
            let frame = FCMMCSWire.frame(tag: .loginRequest, payload: loginPayload, includeVersion: true)
            let metadata = try FCMMCSWire.decodeFramedPayloadMetadata(frame, includesVersion: true)
            require("mcs-login-frame-shape", frame.first == FCMMCSWire.mcsVersion && metadata.tag == MCSMessageTag.loginRequest.rawValue && metadata.payloadLength == loginPayload.count)

            let appData = [
                "crypto-key": "dh=test; p256ecdsa=ignored",
                "encryption": "salt=test",
                "subtype": "wp:receiver.push.com#test"
            ]
            let dataMessagePayload = FCMMCSWire.encodeDataMessageStanzaForTesting(
                appData: appData,
                persistentID: "persistent-1",
                rawData: Data([1, 2, 3])
            )
            let dataMessage = try FCMMCSWire.decodeDataMessageStanza(dataMessagePayload)
            require("data-message-stanza-decode", dataMessage.appData == appData && dataMessage.persistentID == "persistent-1" && dataMessage.rawData == Data([1, 2, 3]))

            #if canImport(Network)
            _ = try FCMMCSWire.makeUnstartedMCSConnection()
            require("network-framework-tls-surface", true)
            #endif

            print("RING_PUSH_PROTOCOL_SPIKE: \(passed ? "PASS" : "FAIL")")
            exit(passed ? 0 : 1)
        } catch {
            print("RING_PUSH_PROTOCOL_SPIKE: ERROR \(error)")
            exit(1)
        }
    }
}
