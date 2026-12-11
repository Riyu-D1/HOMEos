import Foundation
import Testing
@testable import HomeCore

struct HiveAPIClientTests {
    @Test func beekeeperUnauthorizedAndErrorResponsesMapDistinctly() async throws {
        let unauthorizedClient = ScriptedHTTPClient { _ in
            HTTPResponse(statusCode: 401, headers: [:], body: Data())
        }
        do {
            _ = try await HiveAPIClient(httpClient: unauthorizedClient).getAll(idToken: "fixture-token")
            Issue.record("Expected 401 to throw")
        } catch let error as HiveError {
            #expect(error == .unauthorized)
        }

        let serverErrorClient = ScriptedHTTPClient { _ in
            HTTPResponse(statusCode: 500, headers: [:], body: Data("synthetic server error".utf8))
        }
        do {
            _ = try await HiveAPIClient(httpClient: serverErrorClient).getAll(idToken: "fixture-token")
            Issue.record("Expected 500 to throw")
        } catch let error as HiveError {
            guard case .api(let message) = error else {
                Issue.record("Expected API error, got \(error)")
                return
            }
            #expect(message.contains("HTTP 500"))
            #expect(!message.contains("fixture-token"))
        }

        let malformedClient = ScriptedHTTPClient { _ in
            HTTPResponse(statusCode: 200, headers: [:], body: Data("not json".utf8))
        }
        do {
            _ = try await HiveAPIClient(httpClient: malformedClient).getAll(idToken: "fixture-token")
            Issue.record("Expected malformed JSON to throw")
        } catch let error as HiveError {
            guard case .invalidResponse = error else {
                Issue.record("Expected invalid-response error, got \(error)")
                return
            }
        }
    }


    @Test func rememberedDeviceCheckTreatsCognitoClientErrorsAsNotRegistered() async throws {
        let http = ScriptedHTTPClient { _ in
            HTTPResponse(statusCode: 400, headers: [:], body: Data(#"{"__type":"NotAuthorizedException","message":"synthetic access-token rejection"}"#.utf8))
        }
        let service = HiveAuthService(
            username: "fixture@example.com",
            password: "synthetic-password",
            deviceCredentials: HiveDeviceCredentials(deviceGroupKey: "synthetic-group", deviceKey: "synthetic-device", devicePassword: "synthetic-device-password"),
            httpClient: http,
            configurationProvider: { HiveLoginConfiguration(poolID: "eu-west-1_fixture", clientID: "fixture-client", region: "eu-west-1") }
        )
        await service.setAccessToken("fixture-access-token")
        #expect(try await service.isDeviceRegistered() == false)
    }

    @Test func cognitoErrorBodiesMapToAuthenticationErrors() async throws {
        try await expectCognitoError(
            body: #"{"__type":"UserNotFoundException","message":"synthetic user missing"}"#,
            expected: .invalidUsername
        ) { client in
            _ = try await client.initiateAuth(flow: "USER_SRP_AUTH", parameters: [:])
        }
        try await expectCognitoError(
            body: #"{"__type":"NotAuthorizedException","message":"Invalid Refresh Token"}"#,
            expected: .refreshTokenExpired
        ) { client in
            _ = try await client.initiateAuth(flow: "REFRESH_TOKEN_AUTH", parameters: [:])
        }
        try await expectCognitoError(
            body: #"{"__type":"NotAuthorizedException","message":"synthetic secret rejected"}"#,
            expected: .invalidPassword
        ) { client in
            _ = try await client.initiateAuth(flow: "USER_SRP_AUTH", parameters: [:])
        }
        try await expectCognitoError(
            body: #"{"__type":"CodeMismatchException","message":"synthetic code mismatch"}"#,
            expected: .invalidOneTimeCode
        ) { client in
            _ = try await client.respondToAuthChallenge(challengeName: "SMS_MFA", responses: [:])
        }
        try await expectCognitoError(
            body: #"{"__type":"ResourceNotFoundException","message":"synthetic device missing"}"#,
            expected: .invalidDeviceAuthentication
        ) { client in
            _ = try await client.getDevice(accessToken: "fixture-access", deviceKey: "fixture-device")
        }
    }

    private func expectCognitoError(body: String, expected: HiveError, operation: (HiveCognitoClient) async throws -> Void) async throws {
        let http = ScriptedHTTPClient { _ in
            HTTPResponse(statusCode: 400, headers: [:], body: Data(body.utf8))
        }
        let client = HiveCognitoClient(httpClient: http, region: "eu-west-1", clientID: "fixture-client")
        do {
            try await operation(client)
            Issue.record("Expected Cognito error \(expected)")
        } catch let error as HiveError {
            #expect(error == expected)
        }
    }
}
