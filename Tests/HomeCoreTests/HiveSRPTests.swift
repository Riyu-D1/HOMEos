import Foundation
import Testing
import BigInt
@testable import HomeCore

struct HiveSRPTests {
    @Test func passwordAuthenticationKeyAndSignatureMatchSyntheticReferenceVector() throws {
        let smallA = BigUInt("1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef", radix: 16)!
        let srp = try HiveSRP(smallA: smallA)
        #expect(srp.largeAHex == "15b7895288cf65bac7eb75811c21e9e5d6b0c3616fec42a6f594704b7e4f51b149be77e532e4cd7cfe789e59d87dd41cbe22808c1506f2275308d5da8caa45d67149d8443940fed8b8de745c5f0423b011f40e30c46a4144b3efff5b63c565e8f6fe9bda16ca3e5c7f52675c32e311e826308995bffa395c562600441efbce9e6e8efd9abbb0b3840df6e713e8d1ebdb64e4aa12e51e4ec02412b7ab79962bbd3ffa34160bb55e4a266fe7cf1098596e96d25a17d50434d09c608fd68a3f3d72f3260ef630a96440503703c9ec3df24f17f6d5838b31b628bf36748d91565aadce9488e5926dd5774b7d86dfe651063b46e1933463297462257822a01d879e113bb2bb28bd4263fff5b110dcbbd5f228cd390cd81f93e7c0bed9d4eafe30a5e846ebff974064bb7c64a31f37f9789a26d8c48d6ad05ac735313b53457e4a9cfbffba3a34f8d910da327a5ed5c9279bd2246f8a8bd45bfa04d9b4e674f0539b810d17cc15610e747c89cc94d3058affb47bfed7f7da4e6ccc8a4b3ca5367a2ecf")

        let key = try srp.passwordAuthenticationKey(
            poolID: "eu-west-1_synthetic",
            userID: "synthetic-user-001",
            password: "correct fixture password",
            serverBHex: "abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890",
            saltHex: "aa801234567890ab"
        )
        #expect(key.hexString == "0fbd8fe15c9fe5bde056a6903dee57a8")

        let signature = HiveSRP.passwordClaimSignature(
            hkdf: key,
            prefix: "synthetic",
            username: "synthetic-user-001",
            secretBlockBase64: "c3ludGhldGljIHNlY3JldCBibG9jaw==",
            timestamp: "Sat Dec 7 10:20:30 UTC 2024"
        )
        #expect(signature?.base64EncodedString() == "7qCAlRSM9J6Yp6IoIWk+Uq07nK1gxkYVJdAGdUowCmo=")
    }


    @Test func deviceAuthenticationKeyAndSignatureMatchSyntheticReferenceVector() throws {
        let smallA = BigUInt("1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef", radix: 16)!
        let srp = try HiveSRP(smallA: smallA)
        let key = try srp.deviceAuthenticationKey(
            deviceGroupKey: "synthetic-group",
            deviceKey: "synthetic-device-key",
            devicePassword: "synthetic-device-password",
            serverBHex: "abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890",
            saltHex: "aa801234567890ab"
        )
        #expect(key.hexString == "229a489c1d26eb3ad20e7044e70fbd55")

        let signature = HiveSRP.passwordClaimSignature(
            hkdf: key,
            prefix: "synthetic-group",
            username: "synthetic-device-key",
            secretBlockBase64: "c3ludGhldGljIHNlY3JldCBibG9jaw==",
            timestamp: "Sat Dec 7 10:20:30 UTC 2024"
        )
        #expect(signature?.base64EncodedString() == "8zgp03jaS6kJVH/Yoy4194Mcp6jEvmOT7aKxNrZPjXg=")
    }

    @Test func deviceVerifierMatchesSyntheticReferenceVector() throws {
        let verifier = try HiveSRP.generateDeviceVerifier(
            deviceGroupKey: "synthetic-group",
            deviceKey: "synthetic-device-key",
            devicePassword: "synthetic-device-password",
            saltHex: "00112233445566778899aabbccddeeff"
        )
        #expect(verifier.salt == "00112233445566778899aabbccddeeff")
        #expect(verifier.verifier == "00edd46338231d9ad13cf23e1015620155998211d7c071cac3b76ebee79bc8154c10e2e37d2909edce5736218f52ce361940ea1abe60f7e36c9f58ca292ece734a13718e63ff529b091e7d73819ce4bd13b33b9bffd96930fbdf3a8d072ea4c632778a8f0738af92735142d12b3761f474727da43909711f6a448036cb952393a3236763b58f701fa4dda3837e0cc633ff493f141faef1e278e0e677197d6ca28bb3579682bdf3523098fa714d2c85e82b4b9f6ec7d0b3a400cf822d9840303f5e5a8a5ca2d69b7e4075d946d52f8f2d2fde814b528dfd911827c5588c9578a51364640831241ec2a6f8e88982c1ef4570bb1f84531a099343a011c456ca75a9821d5b8aa3e2bd466ccd00ace7ead444dd03618823afcd89321796f3a3dc2f33e4dd7dbbd4c40da28330d5b30648a8c2c0a85afac28033ff002baf150129e42b3772c2a4b3b1e88ae5d5fd94ca8cac629eb4ebf3495f2416cce98ec1a1723d392e5619b6ed195a8fab608e4ff2b09371e888c41815193af1d0060eecfaaf1730b1")
    }

    @Test func cognitoTimestampOnlyRemovesZeroPaddingFromDay() throws {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(identifier: "UTC")
        components.year = 2024
        components.month = 12
        components.day = 7
        components.hour = 4
        components.minute = 5
        components.second = 6
        let date = components.date!
        #expect(HiveSRP.cognitoTimestamp(date: date) == "Sat Dec 7 04:05:06 UTC !2024".replacingOccurrences(of: "!", with: ""))
    }

    @Test func paddedHexAppliesCognitoSignAndBytePadding() {
        #expect(HiveSRP.paddedHex("abc") == "0abc")
        #expect(HiveSRP.paddedHex("80") == "0080")
        #expect(HiveSRP.paddedHex("7f") == "7f")
    }
}
