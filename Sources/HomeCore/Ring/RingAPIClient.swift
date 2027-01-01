import Foundation

public struct RingAPIClient: Sendable {
    public static let oauthURL = URL(string: "https://oauth.ring.com/oauth/token")!
    public static let clientAPIBaseURL = URL(string: "https://api.ring.com/clients_api/")!
    public static let snapshotBaseURL = URL(string: "https://app-snaps.ring.com/snapshots/")!

    private let httpClient: any HTTPClient
    private let dateProvider: @Sendable () -> Date

    public init(httpClient: any HTTPClient = URLSessionHTTPClient(), dateProvider: @escaping @Sendable () -> Date = Date.init) {
        self.httpClient = httpClient
        self.dateProvider = dateProvider
    }

    public func passwordLogin(username: String, password: String, hardwareID: String, oneTimeCode: String? = nil) async throws -> RingLoginResult {
        let fields: [String: String] = [
            "client_id": "ring_official_android",
            "scope": "client",
            "grant_type": "password",
            "username": username,
            "password": password
        ]
        let response = try await oauthRequest(fields: fields, hardwareID: hardwareID, oneTimeCode: oneTimeCode)
        if response.statusCode == 412 {
            // Only allowlisted protocol fields (tsv_state) are logged; the
            // vendor phone number and challenge text stay transient in memory.
            let state = (try? JSONValue.decode(data: response.body))?["tsv_state"]?.stringValue
            RingDiagnostics.logAuthChallenge(state: state)
            return .needsOneTimeCode(prompt: twoFactorPrompt(responseBody: response.body))
        }
        if response.statusCode == 400 || response.statusCode == 401, let body = try? JSONValue.decode(data: response.body) {
            if body["error"]?.stringValue?.hasPrefix("Verification Code") == true {
                throw RingError.invalidOneTimeCode
            }
            if body["error"]?.stringValue == "invalid_grant" {
                throw RingError.invalidUsernameOrPassword
            }
        }
        let object = try decodeSuccessfulJSON(response, operation: "Ring password login")
        return .authenticated(try tokenSet(from: object))
    }

    public func refresh(refreshToken: String, hardwareID: String) async throws -> RingTokenSet {
        let response = try await oauthRequest(fields: [
            "client_id": "ring_official_android",
            "scope": "client",
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ], hardwareID: hardwareID, oneTimeCode: nil)
        if response.statusCode == 400 || response.statusCode == 401 {
            if let body = try? JSONValue.decode(data: response.body), body["error"]?.stringValue == "invalid_grant" {
                throw RingError.reauthenticationRequired
            }
        }
        if response.statusCode == 429 {
            throw RingError.rateLimited(retryAfterSeconds: retryAfter(response))
        }
        let object = try decodeSuccessfulJSON(response, operation: "Ring token refresh")
        return try tokenSet(from: object)
    }

    public func createSession(accessToken: String, hardwareID: String, deviceModel: String = "ring-doorbell:HOMEos") async throws {
        let body: JSONValue = .object([
            "device": .object([
                "hardware_id": .string(hardwareID),
                "metadata": .object([
                    "api_version": .string("11"),
                    "device_model": .string(deviceModel)
                ]),
                "os": .string("android")
            ])
        ])
        let request = try HTTPRequest.json(
            url: Self.clientAPIBaseURL.appendingPathComponent("session"),
            method: .post,
            value: body,
            headers: authorizedHeaders(accessToken: accessToken, hardwareID: hardwareID),
            timeoutInterval: 20
        )
        let response = try await httpClient.send(request)
        if response.statusCode == 429 {
            throw RingError.rateLimited(retryAfterSeconds: retryAfter(response))
        }
        guard (200..<300).contains(response.statusCode) else {
            throw error(for: response, operation: "Ring session creation")
        }
    }

    public func ringDevices(accessToken: String, hardwareID: String) async throws -> JSONValue {
        try await jsonGET(path: "ring_devices", accessToken: accessToken, hardwareID: hardwareID, operation: "Ring device fetch")
    }

    public func deviceHistory(deviceNativeID: String, limit: Int = 10, accessToken: String, hardwareID: String) async throws -> Data {
        let deviceNativeID = try validatedNumericID(deviceNativeID)
        var components = URLComponents(url: Self.clientAPIBaseURL.appendingPathComponent("doorbots/\(deviceNativeID)/history"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "limit", value: String(limit))]
        guard let url = components?.url else { throw RingError.invalidResponse("Invalid Ring event URL") }
        let request = HTTPRequest(url: url, method: .get, headers: authorizedHeaders(accessToken: accessToken, hardwareID: hardwareID), timeoutInterval: 20)
        let response = try await httpClient.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw error(for: response, operation: "Ring event history fetch")
        }
        return response.body
    }

    public func setCameraLight(_ on: Bool, deviceNativeID: String, accessToken: String, hardwareID: String) async throws {
        let deviceNativeID = try validatedNumericID(deviceNativeID)
        try await emptyPUT(path: "doorbots/\(deviceNativeID)/floodlight_light_\(on ? "on" : "off")", accessToken: accessToken, hardwareID: hardwareID, operation: "Ring light command")
    }

    public func setSiren(_ on: Bool, deviceNativeID: String, accessToken: String, hardwareID: String) async throws {
        let deviceNativeID = try validatedNumericID(deviceNativeID)
        try await emptyPUT(path: "doorbots/\(deviceNativeID)/siren_\(on ? "on" : "off")", accessToken: accessToken, hardwareID: hardwareID, operation: "Ring siren command")
    }

    public func recordingURL(dingID: String, transcoded: Bool = false, accessToken: String, hardwareID: String) async throws -> URL {
        let dingID = try validatedNumericID(dingID)
        let path = transcoded ? "recording" : "share/play"
        var components = URLComponents(url: Self.clientAPIBaseURL.appendingPathComponent("dings/\(dingID)/\(path)"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "disable_redirect", value: "true")]
        guard let url = components?.url else { throw RingError.invalidResponse("Invalid Ring recording URL") }
        let object = try await jsonGET(url: url, accessToken: accessToken, hardwareID: hardwareID, operation: "Ring recording URL fetch")
        guard let urlString = object["url"]?.stringValue,
              let recordingURL = URL(string: urlString),
              recordingURL.scheme?.lowercased() == "https",
              recordingURL.host != nil else {
            throw RingError.invalidResponse("Ring recording response did not contain a valid HTTPS URL")
        }
        return recordingURL
    }

    public func snapshot(deviceNativeID: String, accessToken: String, hardwareID: String) async throws -> Data {
        let deviceNativeID = try validatedNumericID(deviceNativeID)
        var components = URLComponents(url: Self.snapshotBaseURL.appendingPathComponent("next/\(deviceNativeID)"), resolvingAgainstBaseURL: false)
        let oldestMilliseconds = Int(dateProvider().addingTimeInterval(-30).timeIntervalSince1970 * 1000)
        components?.queryItems = [URLQueryItem(name: "after-ms", value: String(oldestMilliseconds)), URLQueryItem(name: "max-wait-ms", value: "10000"), URLQueryItem(name: "extras", value: "force")]
        guard let url = components?.url else { throw RingError.invalidResponse("Invalid Ring snapshot URL") }
        var headers = authorizedHeaders(accessToken: accessToken, hardwareID: hardwareID)
        headers["accept"] = "image/jpeg"
        let started = Date()
        let response: HTTPResponse
        do {
            response = try await httpClient.send(HTTPRequest(url: url, method: .get, headers: headers, timeoutInterval: 11))
        } catch {
            RingDiagnostics.log.info("snapshot transport-error after \(Date().timeIntervalSince(started), format: .fixed(precision: 1), privacy: .public)s: \(String(describing: type(of: error)), privacy: .public)")
            throw error
        }
        RingDiagnostics.log.info("snapshot status=\(response.statusCode, privacy: .public) bytes=\(response.body.count, privacy: .public) after \(Date().timeIntervalSince(started), format: .fixed(precision: 1), privacy: .public)s")
        guard (200..<300).contains(response.statusCode), !response.body.isEmpty else {
            throw error(for: response, operation: "Ring snapshot fetch")
        }
        return response.body
    }

    /// Ticket for Ring's live-view signalling WebSocket.
    public func signallingTicket(accessToken: String, hardwareID: String) async throws -> String {
        let response = try await httpClient.send(HTTPRequest(url: RingLiveSignalling.ticketURL, method: .post, headers: authorizedHeaders(accessToken: accessToken, hardwareID: hardwareID), timeoutInterval: 15))
        guard let ticket = try decodeSuccessfulJSON(response, operation: "Ring live-view ticket")["ticket"]?.stringValue, !ticket.isEmpty else {
            throw RingError.invalidResponse("Ring live-view ticket response had no ticket")
        }
        return ticket
    }

    private func oauthRequest(fields: [String: String], hardwareID: String, oneTimeCode: String?) async throws -> HTTPResponse {
        let headers = [
            "2fa-support": "true",
            "2fa-code": oneTimeCode ?? "",
            "hardware_id": hardwareID,
            "User-Agent": "android:com.ringapp",
            "accept": "application/json",
            "content-type": "application/x-www-form-urlencoded;charset=UTF-8",
            "authorization": "Basic " + Data("ring_official_android:".utf8).base64EncodedString()
        ]
        return try await httpClient.send(HTTPRequest(
            url: Self.oauthURL,
            method: .post,
            headers: headers,
            body: formEncoded(fields),
            timeoutInterval: 20
        ))
    }

    private func jsonGET(path: String, accessToken: String, hardwareID: String, operation: String) async throws -> JSONValue {
        try await jsonGET(url: Self.clientAPIBaseURL.appendingPathComponent(path), accessToken: accessToken, hardwareID: hardwareID, operation: operation)
    }

    private func jsonGET(url: URL, accessToken: String, hardwareID: String, operation: String) async throws -> JSONValue {
        let request = HTTPRequest(url: url, method: .get, headers: authorizedHeaders(accessToken: accessToken, hardwareID: hardwareID), timeoutInterval: 20)
        let response = try await httpClient.send(request)
        return try decodeSuccessfulJSON(response, operation: operation)
    }

    private func emptyPUT(path: String, accessToken: String, hardwareID: String, operation: String) async throws {
        var headers = authorizedHeaders(accessToken: accessToken, hardwareID: hardwareID)
        headers["content-type"] = "application/json"
        let request = HTTPRequest(url: Self.clientAPIBaseURL.appendingPathComponent(path), method: .put, headers: headers, body: Data("null".utf8), timeoutInterval: 20)
        let response = try await httpClient.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw error(for: response, operation: operation)
        }
    }

    private func authorizedHeaders(accessToken: String, hardwareID: String) -> [String: String] {
        [
            "authorization": "Bearer \(accessToken)",
            "hardware_id": hardwareID,
            "User-Agent": "android:com.ringapp",
            "accept": "application/json"
        ]
    }

    private func tokenSet(from object: JSONValue) throws -> RingTokenSet {
        guard let accessToken = object["access_token"]?.stringValue,
              let refreshToken = object["refresh_token"]?.stringValue,
              let expiresIn = object["expires_in"]?.doubleValue else {
            throw RingError.invalidResponse("Ring OAuth response did not contain access token, refresh token and expiry")
        }
        return RingTokenSet(accessToken: accessToken, refreshToken: refreshToken, expiresAt: dateProvider().addingTimeInterval(expiresIn))
    }

    private func decodeSuccessfulJSON(_ response: HTTPResponse, operation: String) throws -> JSONValue {
        guard (200..<300).contains(response.statusCode) else {
            throw error(for: response, operation: operation)
        }
        do {
            return try JSONValue.decode(data: response.body)
        } catch {
            throw RingError.invalidResponse("\(operation) returned malformed JSON")
        }
    }

    private func error(for response: HTTPResponse, operation: String) -> RingError {
        if response.statusCode == 401 { return .unauthorized }
        if response.statusCode == 429 { return .rateLimited(retryAfterSeconds: retryAfter(response)) }
        if response.statusCode == 400 || response.statusCode == 403 {
            if let body = try? JSONValue.decode(data: response.body) {
                if body["error"]?.stringValue == "invalid_grant" { return .reauthenticationRequired }
                if let description = body["error_description"]?.stringValue, description.contains("username") || description.contains("password") {
                    return .invalidUsernameOrPassword
                }
            }
        }
        let bodyText = String(data: response.body, encoding: .utf8)?.replacingOccurrences(of: "\n", with: " ") ?? ""
        return .api("\(operation) failed with HTTP \(response.statusCode)" + (bodyText.isEmpty ? "" : ": \(bodyText)"))
    }

    private func validatedNumericID(_ value: String) throws -> String {
        guard !value.isEmpty, value.allSatisfy({ $0 >= "0" && $0 <= "9" }) else {
            throw RingError.invalidResponse("Ring numeric device/event identifier was empty or malformed")
        }
        return value
    }

    private func formEncoded(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields
            .sorted { $0.key < $1.key }
            .map { key, value in
                let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
                let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return encodedKey + "=" + encodedValue
            }
            .joined(separator: "&")
        return Data(body.utf8)
    }

    private func retryAfter(_ response: HTTPResponse) -> Int? {
        guard let header = response.headers.first(where: { $0.key.lowercased() == "retry-after" }) else { return nil }
        return Int(header.value)
    }

    private func twoFactorPrompt(responseBody: Data) -> String {
        guard let body = try? JSONValue.decode(data: responseBody), let state = body["tsv_state"]?.stringValue else {
            return "Enter the Ring verification code sent to your text/email"
        }
        if state == "totp" {
            return "Enter the Ring verification code from your authenticator app"
        }
        switch state {
        case "sms":
            return "Enter the Ring verification code sent by text message"
        case "email":
            return "Enter the Ring verification code sent by email"
        default:
            return "Enter the Ring verification code sent by Ring"
        }
    }
}
