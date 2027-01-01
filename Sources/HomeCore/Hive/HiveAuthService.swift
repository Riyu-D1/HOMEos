import Foundation
import BigInt

struct HiveLoginConfigurationProvider: Sendable {
    let httpClient: any HTTPClient
    var url: URL = URL(string: "https://sso.hivehome.com/")!
    var timeoutInterval: TimeInterval = 5

    func fetch() async throws -> HiveLoginConfiguration {
        let request = HTTPRequest(url: url, method: .get, timeoutInterval: timeoutInterval)
        let response: HTTPResponse
        do {
            response = try await httpClient.send(request)
        } catch {
            throw HiveError.network(error.localizedDescription)
        }
        guard (200..<300).contains(response.statusCode), let html = String(data: response.body, encoding: .utf8) else {
            throw HiveError.invalidResponse("Hive SSO configuration returned HTTP \(response.statusCode)")
        }
        guard let poolID = Self.scriptValue(named: "HiveSSOPoolId", in: html),
              let clientID = Self.scriptValue(named: "HiveSSOPublicCognitoClientId", in: html) else {
            throw HiveError.invalidResponse("Hive SSO configuration did not contain Cognito pool/client identifiers")
        }
        let region = poolID.split(separator: "_", maxSplits: 1).first.map(String.init) ?? poolID
        return HiveLoginConfiguration(poolID: poolID, clientID: clientID, region: region)
    }

    static func scriptValue(named name: String, in html: String) -> String? {
        let pattern = #"window\."# + NSRegularExpression.escapedPattern(for: name) + #"\s*=\s*['\"]([^'\"]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..<html.endIndex, in: html)),
              let range = Range(match.range(at: 1), in: html) else {
            return nil
        }
        return String(html[range])
    }
}

actor HiveAuthService {
    typealias ConfigurationProvider = @Sendable () async throws -> HiveLoginConfiguration

    private let httpClient: any HTTPClient
    private let configurationProvider: ConfigurationProvider
    private let dateProvider: @Sendable () -> Date
    private let devicePasswordProvider: @Sendable () -> String
    private let deviceSaltProvider: @Sendable () -> String
    private let requestedSmallA: BigUInt?

    private var configuration: HiveLoginConfiguration?
    private var client: HiveCognitoClient?
    private var srp: HiveSRP?
    private var userID: String?

    private(set) var username: String
    private var password: String
    private(set) var accessToken: String?
    private(set) var deviceGroupKey: String?
    private(set) var deviceKey: String?
    private(set) var devicePassword: String?

    init(
        username: String,
        password: String,
        deviceCredentials: HiveDeviceCredentials? = nil,
        httpClient: any HTTPClient,
        configurationProvider: @escaping ConfigurationProvider,
        dateProvider: @escaping @Sendable () -> Date = Date.init,
        devicePasswordProvider: @escaping @Sendable () -> String = HiveSRP.randomDevicePassword,
        deviceSaltProvider: @escaping @Sendable () -> String = { HiveSRP.paddedHex(BigUInt(HiveSRP.randomBytes(16))) },
        requestedSmallA: BigUInt? = nil
    ) {
        self.username = username.lowercased()
        self.password = password
        self.deviceGroupKey = deviceCredentials?.deviceGroupKey
        self.deviceKey = deviceCredentials?.deviceKey
        self.devicePassword = deviceCredentials?.devicePassword
        self.httpClient = httpClient
        self.configurationProvider = configurationProvider
        self.dateProvider = dateProvider
        self.devicePasswordProvider = devicePasswordProvider
        self.deviceSaltProvider = deviceSaltProvider
        self.requestedSmallA = requestedSmallA
    }

    func setAccessToken(_ token: String?) {
        accessToken = token
    }

    /// Drops all in-memory SRP/Cognito secret material once a flow reaches a
    /// terminal state (failure, cancellation, sign-out or completion).
    func clearPendingSecrets() {
        password = ""
        srp = nil
        userID = nil
        devicePassword = nil
        accessToken = nil
    }

    // Credentials are immutable for the lifetime of a service so an operational
    // refresh cannot mutate an interactive authentication flow that is awaiting 2FA.

    func login() async throws -> JSONValue {
        let client = try await cognitoClient()
        let srp = try currentSRP()
        let auth = try await client.initiateAuth(flow: "USER_SRP_AUTH", parameters: [
            "USERNAME": username,
            "SRP_A": srp.largeAHex
        ])
        guard auth["ChallengeName"]?.stringValue == "PASSWORD_VERIFIER" else {
            return auth
        }
        guard let challengeParameters = auth["ChallengeParameters"]?.objectValue else {
            throw HiveError.invalidResponse("PASSWORD_VERIFIER challenge did not contain parameters")
        }
        let responses = try processPasswordChallenge(challengeParameters)
        let result = try await client.respondToAuthChallenge(challengeName: "PASSWORD_VERIFIER", responses: responses)
        absorbDeviceMetadata(from: result)
        return result
    }

    func deviceLogin() async throws -> JSONValue {
        guard let deviceKey else { throw HiveError.invalidDeviceAuthentication }
        let client = try await cognitoClient()
        let srp = try currentSRP()
        let initial = try await client.respondToAuthChallenge(challengeName: "DEVICE_SRP_AUTH", responses: [
            "USERNAME": username,
            "SRP_A": srp.largeAHex,
            "DEVICE_KEY": deviceKey
        ])
        guard let challengeParameters = initial["ChallengeParameters"]?.objectValue else {
            if initial["ChallengeName"]?.stringValue != nil { return initial }
            throw HiveError.invalidResponse("DEVICE_SRP_AUTH did not return challenge parameters")
        }
        let responses = try processDeviceChallenge(challengeParameters)
        return try await client.respondToAuthChallenge(challengeName: "DEVICE_PASSWORD_VERIFIER", responses: responses)
    }

    func sms2FA(code: String, challengeResult: JSONValue) async throws -> JSONValue {
        guard let session = challengeResult["Session"]?.stringValue else { throw HiveError.missingSession }
        guard let userID else { throw HiveError.missingSession }
        let client = try await cognitoClient()
        do {
            let result = try await client.respondToAuthChallenge(
                challengeName: "SMS_MFA",
                responses: ["SMS_MFA_CODE": code, "USERNAME": userID],
                session: session
            )
            absorbDeviceMetadata(from: result)
            return result
        } catch HiveError.invalidPassword {
            throw HiveError.invalidOneTimeCode
        }
    }

    func registerDevice(deviceName: String) async throws -> HiveDeviceCredentials {
        guard let accessToken, let deviceGroupKey, let deviceKey else {
            throw HiveError.invalidDeviceAuthentication
        }
        let password = devicePasswordProvider()
        let verifier = try HiveSRP.generateDeviceVerifier(deviceGroupKey: deviceGroupKey, deviceKey: deviceKey, devicePassword: password, saltHex: deviceSaltProvider())
        guard let saltData = HiveSRP.dataFromHexEven(verifier.salt),
              let verifierData = HiveSRP.dataFromHexEven(verifier.verifier) else {
            throw HiveError.invalidResponse("Generated device verifier was not valid hex")
        }
        let client = try await cognitoClient()
        do {
            _ = try await client.confirmDevice(
                accessToken: accessToken,
                deviceKey: deviceKey,
                deviceName: deviceName,
                passwordVerifier: verifierData.base64EncodedString(),
                salt: saltData.base64EncodedString()
            )
            _ = try await client.updateDeviceStatus(accessToken: accessToken, deviceKey: deviceKey, remembered: true)
        } catch HiveError.invalidPassword {
            throw HiveError.invalidDeviceAuthentication
        }
        devicePassword = password
        return HiveDeviceCredentials(deviceGroupKey: deviceGroupKey, deviceKey: deviceKey, devicePassword: password)
    }

    func refreshToken(_ token: String) async throws -> JSONValue {
        var parameters = ["REFRESH_TOKEN": token]
        if let deviceKey {
            parameters["DEVICE_KEY"] = deviceKey
        }
        return try await cognitoClient().initiateAuth(flow: "REFRESH_TOKEN_AUTH", parameters: parameters)
    }

    func isDeviceRegistered(accessToken: String? = nil, deviceKey: String? = nil) async throws -> Bool {
        guard let token = accessToken ?? self.accessToken, let key = deviceKey ?? self.deviceKey else { return false }
        do {
            let result = try await cognitoClient().getDevice(accessToken: token, deviceKey: key)
            guard let attributes = result["Device"]?["DeviceAttributes"]?.arrayValue else { return false }
            return attributes.contains {
                $0["Name"]?.stringValue == "dev:device_remembered_status" && $0["Value"]?.stringValue == "remembered"
            }
        } catch HiveError.network(_) {
            throw HiveError.api("Could not reach Cognito while checking remembered-device status")
        } catch is HiveError {
            return false
        }
    }

    func forgetDevice(accessToken: String, deviceKey: String) async throws {
        _ = try await cognitoClient().forgetDevice(accessToken: accessToken, deviceKey: deviceKey)
    }

    private func processPasswordChallenge(_ parameters: [String: JSONValue]) throws -> [String: String] {
        guard let configuration,
              let userIDForSRP = parameters["USER_ID_FOR_SRP"]?.stringValue,
              let salt = parameters["SALT"]?.stringValue,
              let serverB = parameters["SRP_B"]?.stringValue,
              let secretBlock = parameters["SECRET_BLOCK"]?.stringValue else {
            throw HiveError.invalidResponse("PASSWORD_VERIFIER challenge was missing required fields")
        }
        userID = userIDForSRP
        let poolSuffix = configuration.poolID.split(separator: "_", maxSplits: 1).last.map(String.init) ?? configuration.poolID
        let hkdf = try currentSRP().passwordAuthenticationKey(
            poolID: configuration.poolID,
            userID: userIDForSRP,
            password: password,
            serverBHex: serverB,
            saltHex: salt
        )
        let timestamp = HiveSRP.cognitoTimestamp(date: dateProvider())
        guard let signature = HiveSRP.passwordClaimSignature(
            hkdf: hkdf,
            prefix: poolSuffix,
            username: userIDForSRP,
            secretBlockBase64: secretBlock,
            timestamp: timestamp
        ) else {
            throw HiveError.invalidResponse("PASSWORD_VERIFIER secret block was not valid base64")
        }
        var responses = [
            "TIMESTAMP": timestamp,
            "USERNAME": userIDForSRP,
            "PASSWORD_CLAIM_SECRET_BLOCK": secretBlock,
            "PASSWORD_CLAIM_SIGNATURE": signature.base64EncodedString()
        ]
        if let deviceKey {
            responses["DEVICE_KEY"] = deviceKey
        }
        return responses
    }

    private func processDeviceChallenge(_ parameters: [String: JSONValue]) throws -> [String: String] {
        guard let deviceGroupKey, let deviceKey, let devicePassword,
              let challengeUsername = parameters["USERNAME"]?.stringValue,
              let salt = parameters["SALT"]?.stringValue,
              let serverB = parameters["SRP_B"]?.stringValue,
              let secretBlock = parameters["SECRET_BLOCK"]?.stringValue else {
            throw HiveError.invalidResponse("DEVICE_PASSWORD_VERIFIER challenge was missing required fields")
        }
        let hkdf = try currentSRP().deviceAuthenticationKey(
            deviceGroupKey: deviceGroupKey,
            deviceKey: deviceKey,
            devicePassword: devicePassword,
            serverBHex: serverB,
            saltHex: salt
        )
        let timestamp = HiveSRP.cognitoTimestamp(date: dateProvider())
        guard let signature = HiveSRP.passwordClaimSignature(
            hkdf: hkdf,
            prefix: deviceGroupKey,
            username: deviceKey,
            secretBlockBase64: secretBlock,
            timestamp: timestamp
        ) else {
            throw HiveError.invalidResponse("DEVICE_PASSWORD_VERIFIER secret block was not valid base64")
        }
        return [
            "TIMESTAMP": timestamp,
            "USERNAME": challengeUsername,
            "PASSWORD_CLAIM_SECRET_BLOCK": secretBlock,
            "PASSWORD_CLAIM_SIGNATURE": signature.base64EncodedString(),
            "DEVICE_KEY": deviceKey
        ]
    }

    private func absorbDeviceMetadata(from result: JSONValue) {
        guard let authentication = result["AuthenticationResult"] else { return }
        accessToken = authentication["AccessToken"]?.stringValue ?? accessToken
        if let metadata = authentication["NewDeviceMetadata"] {
            deviceGroupKey = metadata["DeviceGroupKey"]?.stringValue ?? deviceGroupKey
            deviceKey = metadata["DeviceKey"]?.stringValue ?? deviceKey
        }
    }

    private func currentSRP() throws -> HiveSRP {
        if let srp { return srp }
        let created = try HiveSRP(smallA: requestedSmallA)
        srp = created
        return created
    }

    private func cognitoClient() async throws -> HiveCognitoClient {
        if let client { return client }
        let configuration = try await configurationProvider()
        self.configuration = configuration
        let client = HiveCognitoClient(httpClient: httpClient, region: configuration.region, clientID: configuration.clientID)
        self.client = client
        return client
    }
}
