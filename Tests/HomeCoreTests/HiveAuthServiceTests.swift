import Foundation
import Testing
import BigInt
@testable import HomeCore

actor HiveTestRequestCounter {
    private var value = 0
    func next() -> Int {
        value += 1
        return value
    }
}

struct HiveAuthServiceTests {
    private static let salt = "aa801234567890ab"
    private static let serverB = "abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890"
    private static let secretBlock = "c3ludGhldGljIHNlY3JldCBibG9jaw=="

    @Test func passwordLoginUsesCognitoTargetsAndReferenceSignatureThenRegistersDevice() async throws {
        let counter = HiveTestRequestCounter()
        let client = ScriptedHTTPClient { request in
            let step = await counter.next()
            switch (step, request.headers["x-amz-target"]) {
            case (1, "AWSCognitoIdentityProviderService.InitiateAuth"):
                return try jsonResponse([
                    "ChallengeName": .string("PASSWORD_VERIFIER"),
                    "ChallengeParameters": .object([
                        "USER_ID_FOR_SRP": .string("synthetic-user-001"),
                        "SALT": .string(Self.salt),
                        "SRP_B": .string(Self.serverB),
                        "SECRET_BLOCK": .string(Self.secretBlock)
                    ])
                ])
            case (2, "AWSCognitoIdentityProviderService.RespondToAuthChallenge"):
                return try jsonResponse([
                    "AuthenticationResult": .object([
                        "AccessToken": .string("fixture-access"),
                        "IdToken": .string("fixture-id"),
                        "RefreshToken": .string("fixture-refresh"),
                        "ExpiresIn": .number(3600),
                        "NewDeviceMetadata": .object([
                            "DeviceGroupKey": .string("synthetic-group"),
                            "DeviceKey": .string("synthetic-device-key")
                        ])
                    ])
                ])
            case (3, "AWSCognitoIdentityProviderService.ConfirmDevice"),
                 (4, "AWSCognitoIdentityProviderService.UpdateDeviceStatus"):
                return try jsonResponse([:])
            case (5, "AWSCognitoIdentityProviderService.InitiateAuth"):
                return try jsonResponse([
                    "AuthenticationResult": .object([
                        "AccessToken": .string("new-access"),
                        "IdToken": .string("new-id"),
                        "ExpiresIn": .number(3600)
                    ])
                ])
            default:
                return HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"__type":"UnexpectedTestRequest","message":"unexpected request"}"#.utf8))
            }
        }

        let service = HiveAuthService(
            username: "Fixture@Example.com",
            password: "correct fixture password",
            httpClient: client,
            configurationProvider: {
                HiveLoginConfiguration(poolID: "eu-west-1_synthetic", clientID: "fixture-client", region: "eu-west-1")
            },
            dateProvider: { referenceDate() },
            devicePasswordProvider: { "synthetic-device-password" },
            deviceSaltProvider: { "00112233445566778899aabbccddeeff" },
            requestedSmallA: BigUInt("1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef", radix: 16)
        )

        let login = try await service.login()
        #expect(login["AuthenticationResult"]?["AccessToken"]?.stringValue == "fixture-access")
        let device = try await service.registerDevice(deviceName: "HOMEos test")
        #expect(device.deviceKey == "synthetic-device-key")
        _ = try await service.refreshToken("fixture-refresh")

        let recorded = await client.requests()
        #expect(recorded.count == 5)
        let initiateBody = try JSONValue.decode(data: recorded[0].body!)
        #expect(initiateBody["AuthFlow"]?.stringValue == "USER_SRP_AUTH")
        #expect(initiateBody["ClientId"]?.stringValue == "fixture-client")
        #expect(initiateBody["AuthParameters"]?["USERNAME"]?.stringValue == "fixture@example.com")
        #expect(initiateBody["AuthParameters"]?["SRP_A"]?.stringValue == "15b7895288cf65bac7eb75811c21e9e5d6b0c3616fec42a6f594704b7e4f51b149be77e532e4cd7cfe789e59d87dd41cbe22808c1506f2275308d5da8caa45d67149d8443940fed8b8de745c5f0423b011f40e30c46a4144b3efff5b63c565e8f6fe9bda16ca3e5c7f52675c32e311e826308995bffa395c562600441efbce9e6e8efd9abbb0b3840df6e713e8d1ebdb64e4aa12e51e4ec02412b7ab79962bbd3ffa34160bb55e4a266fe7cf1098596e96d25a17d50434d09c608fd68a3f3d72f3260ef630a96440503703c9ec3df24f17f6d5838b31b628bf36748d91565aadce9488e5926dd5774b7d86dfe651063b46e1933463297462257822a01d879e113bb2bb28bd4263fff5b110dcbbd5f228cd390cd81f93e7c0bed9d4eafe30a5e846ebff974064bb7c64a31f37f9789a26d8c48d6ad05ac735313b53457e4a9cfbffba3a34f8d910da327a5ed5c9279bd2246f8a8bd45bfa04d9b4e674f0539b810d17cc15610e747c89cc94d3058affb47bfed7f7da4e6ccc8a4b3ca5367a2ecf")

        let passwordResponse = try JSONValue.decode(data: recorded[1].body!)
        let responses = passwordResponse["ChallengeResponses"]
        #expect(passwordResponse["ChallengeName"]?.stringValue == "PASSWORD_VERIFIER")
        #expect(responses?["TIMESTAMP"]?.stringValue == "Sat Dec 7 10:20:30 UTC 2024")
        #expect(responses?["PASSWORD_CLAIM_SIGNATURE"]?.stringValue == "7qCAlRSM9J6Yp6IoIWk+Uq07nK1gxkYVJdAGdUowCmo=")

        let confirm = try JSONValue.decode(data: recorded[2].body!)
        #expect(confirm["DeviceSecretVerifierConfig"]?["Salt"]?.stringValue == "ABEiM0RVZneImaq7zN3u/w==")
        #expect(confirm["DeviceSecretVerifierConfig"]?["PasswordVerifier"]?.stringValue == "AO3UYzgjHZrRPPI+EBViAVWZghHXwHHKw7duvuebyBVMEOLjfSkJ7c5XNiGPUs42GUDqGr5g9+Nsn1jKKS7Oc0oTcY5j/1KbCR59c4Gc5L0Tszub/9lpMPvfOo0HLqTGMneKjwc4r5JzUULRKzdh9HRyfaQ5CXEfakSANsuVI5OjI2djtY9wH6Tdo4N+DMYz/0k/FB+u8eJ44OZ3GX1soouzV5aCvfNSMJj6cU0shegrS59ux9CzpADPgi2YQDA/XlqKXKLWm35AddlG1S+PLS/egUtSjf2RGCfFWIyVeKUTZGQIMSQewqb46ImCwe9FcLsfhFMaCZNDoBHEVsp1qYIdW4qj4r1GbM0ArOfq1ETdA2GII6/NiTIXlvOj3C8z5N19u9TEDaKDMNWzBkiowsCoWvrCgDP/ACuvFQEp5Cs3csKks7HoiuXV/ZTKjKxinrTr80lfJBbM6Y7BoXI9OS5WGbbtGVqPq2COT/Kwk3HoiMQYFRk68dAGDuz6rxcwsQ==")

        let refresh = try JSONValue.decode(data: recorded[4].body!)
        #expect(refresh["AuthFlow"]?.stringValue == "REFRESH_TOKEN_AUTH")
        #expect(refresh["AuthParameters"]?["REFRESH_TOKEN"]?.stringValue == "fixture-refresh")
        #expect(refresh["AuthParameters"]?["DEVICE_KEY"]?.stringValue == "synthetic-device-key")
    }

    @Test func ssoConfigurationParserReadsHiveScriptValues() throws {
        let html = """
        <script>
            window.HiveSSOPoolId = 'eu-west-1_SamNfoWtf'
            window.HiveSSOCognitoClientId = 'private-client'
            window.HiveSSOPublicCognitoClientId = 'public-client'
        </script>
        """
        #expect(HiveLoginConfigurationProvider.scriptValue(named: "HiveSSOPoolId", in: html) == "eu-west-1_SamNfoWtf")
        #expect(HiveLoginConfigurationProvider.scriptValue(named: "HiveSSOPublicCognitoClientId", in: html) == "public-client")
    }

    private func jsonResponse(_ object: [String: JSONValue]) throws -> HTTPResponse {
        HTTPResponse(statusCode: 200, headers: [:], body: try JSONValue.object(object).encodedData())
    }

    private func referenceDate() -> Date {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(identifier: "UTC")
        components.year = 2024
        components.month = 12
        components.day = 7
        components.hour = 10
        components.minute = 20
        components.second = 30
        return components.date!
    }
}
