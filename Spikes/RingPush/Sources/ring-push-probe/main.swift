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

            let checkin = FCMMCSWire.encodeAndroidCheckinRequest(chromeVersion: "94.0.4606.51")
            let checkinFields = try ProtoReader.parse(checkin)
            require("android-checkin-protobuf-shape", checkinFields.firstLengthDelimited(4) != nil && checkinFields.firstVarint(14) == 3)

            var responseWriter = ProtoWriter()
            responseWriter.writeFixed64Field(7, 0x1234_5678_9abc_def0)
            responseWriter.writeFixed64Field(8, 0x0fed_cba9_8765_4321)
            let credentials = try FCMMCSWire.decodeAndroidCheckinResponse(responseWriter.data)
            require("android-checkin-response-decode", credentials.androidID == 0x1234_5678_9abc_def0 && credentials.securityToken == 0x0fed_cba9_8765_4321)

            let loginPayload = FCMMCSWire.encodeLoginRequest(
                credentials: credentials,
                chromeVersion: "94.0.4606.51",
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
