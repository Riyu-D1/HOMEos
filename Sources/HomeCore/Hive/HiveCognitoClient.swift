import Foundation

struct HiveCognitoClient: Sendable {
    let httpClient: any HTTPClient
    let region: String
    let clientID: String
    var endpoint: URL?
    var timeoutInterval: TimeInterval = 5

    private var baseURL: URL {
        endpoint ?? URL(string: "https://cognito-idp.\(region).amazonaws.com/")!
    }

    func initiateAuth(flow: String, parameters: [String: String]) async throws -> JSONValue {
        try await send(target: "InitiateAuth", body: [
            "AuthFlow": .string(flow),
            "AuthParameters": .object(parameters.mapValues { .string($0) }),
            "ClientId": .string(clientID)
        ])
    }

    func respondToAuthChallenge(challengeName: String, responses: [String: String], session: String? = nil) async throws -> JSONValue {
        var body: [String: JSONValue] = [
            "ChallengeName": .string(challengeName),
            "ChallengeResponses": .object(responses.mapValues { .string($0) }),
            "ClientId": .string(clientID)
        ]
        if let session {
            body["Session"] = .string(session)
        }
        return try await send(target: "RespondToAuthChallenge", body: body)
    }

    func confirmDevice(accessToken: String, deviceKey: String, deviceName: String, passwordVerifier: String, salt: String) async throws -> JSONValue {
        try await send(target: "ConfirmDevice", body: [
            "AccessToken": .string(accessToken),
            "DeviceKey": .string(deviceKey),
            "DeviceName": .string(deviceName),
            "DeviceSecretVerifierConfig": .object([
                "PasswordVerifier": .string(passwordVerifier),
                "Salt": .string(salt)
            ])
        ])
    }

    func updateDeviceStatus(accessToken: String, deviceKey: String, remembered: Bool) async throws -> JSONValue {
        try await send(target: "UpdateDeviceStatus", body: [
            "AccessToken": .string(accessToken),
            "DeviceKey": .string(deviceKey),
            "DeviceRememberedStatus": .string(remembered ? "remembered" : "not_remembered")
        ])
    }

    func getDevice(accessToken: String, deviceKey: String) async throws -> JSONValue {
        try await send(target: "GetDevice", body: [
            "AccessToken": .string(accessToken),
            "DeviceKey": .string(deviceKey)
        ])
    }

    func forgetDevice(accessToken: String, deviceKey: String) async throws -> JSONValue {
        try await send(target: "ForgetDevice", body: [
            "AccessToken": .string(accessToken),
            "DeviceKey": .string(deviceKey)
        ])
    }

    private func send(target: String, body: [String: JSONValue]) async throws -> JSONValue {
        let request = HTTPRequest(
            url: baseURL,
            method: .post,
            headers: [
                "content-type": "application/x-amz-json-1.1",
                "x-amz-target": "AWSCognitoIdentityProviderService.\(target)"
            ],
            body: try JSONValue.object(body).encodedData(),
            timeoutInterval: timeoutInterval
        )
        let response: HTTPResponse
        do {
            response = try await httpClient.send(request)
        } catch HTTPClientError.timeout(let message) {
            throw HiveError.network(message)
        } catch {
            throw HiveError.network(error.localizedDescription)
        }
        let json = try? JSONValue.decode(data: response.body)
        guard (200..<300).contains(response.statusCode) else {
            throw mapError(response: response, json: json)
        }
        guard let json else {
            throw HiveError.invalidResponse("Cognito \(target) did not return JSON")
        }
        return json
    }

    private func mapError(response: HTTPResponse, json: JSONValue?) -> HiveError {
        var code = response.headers["x-amzn-errortype"] ?? json?["__type"]?.stringValue ?? "HTTP \(response.statusCode)"
        if let fragment = code.split(separator: "#").last {
            code = String(fragment)
        }
        if let colon = code.split(separator: ":").first {
            code = String(colon)
        }
        let message = json?["message"]?.stringValue ?? json?["Message"]?.stringValue ?? "HTTP \(response.statusCode)"
        switch code {
        case "UserNotFoundException": return .invalidUsername
        case "NotAuthorizedException":
            if message.localizedCaseInsensitiveContains("Invalid Refresh Token") {
                return .refreshTokenExpired
            }
            return .invalidPassword
        case "CodeMismatchException": return .invalidOneTimeCode
        case "ResourceNotFoundException": return .invalidDeviceAuthentication
        default: return .api("\(code): \(message)")
        }
    }
}
