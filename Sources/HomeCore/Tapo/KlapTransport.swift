import Foundation

actor KlapTransport: TapoTransport {
    let host: String
    private let port: Int
    private let version: KlapVersion
    private let credentials: TapoCredentials
    private let httpClient: any HTTPClient
    private let timeout: TimeInterval

    private var authHash: Data
    private var session: KlapEncryptionSession?
    private var handshakeDone = false
    private var sessionExpiresAt: Date?
    private var sessionCookie: [String: String] = [:]

    init(host: String, port: Int = 80, version: KlapVersion, credentials: TapoCredentials, httpClient: any HTTPClient, timeout: TimeInterval = 5) {
        self.host = host
        self.port = port
        self.version = version
        self.credentials = credentials
        self.httpClient = httpClient
        self.timeout = timeout
        self.authHash = KlapAuthentication.authHash(credentials: credentials, version: version)
    }

    func send(_ plaintext: String) async throws -> JSONValue {
        if !handshakeDone || sessionExpiresAt.map({ $0 <= Date() }) ?? true {
            try await performHandshake()
        }
        guard var encryptionSession = session else {
            throw TapoTransportError.invalidResponse("KLAP handshake did not create an encryption session")
        }
        let encrypted = try encryptionSession.encrypt(Data(plaintext.utf8))
        session = encryptionSession
        let url = try requestURL(path: "/app/request", query: [URLQueryItem(name: "seq", value: String(encrypted.sequence))])
        var headers: [String: String] = [:]
        if let cookie = TapoHTTP.cookieHeader(sessionCookie) {
            headers["cookie"] = cookie
        }
        let response = try await post(url: url, body: encrypted.payload, headers: headers)
        if response.statusCode != 200 {
            if response.statusCode == 403 {
                handshakeDone = false
                throw TapoTransportError.retryable("HTTP 403 after KLAP handshake; session invalidated")
            }
            throw TapoTransportError.transport("Device responded with HTTP \(response.statusCode) to KLAP request")
        }
        guard response.body.count >= 48, (response.body.count - 32) % 16 == 0 else {
            throw TapoTransportError.invalidResponse("KLAP response has invalid length \(response.body.count)")
        }
        let decrypted = try encryptionSession.decrypt(response.body, sequence: encrypted.sequence)
        guard let text = String(data: decrypted, encoding: .utf8) else {
            throw TapoCryptoError.invalidUTF8
        }
        return try JSONValue.decode(string: text)
    }

    func reset() async {
        handshakeDone = false
        session = nil
        sessionExpiresAt = nil
        sessionCookie = [:]
    }

    private func performHandshake() async throws {
        handshakeDone = false
        session = nil
        sessionExpiresAt = nil
        sessionCookie = [:]

        let localSeed = TapoCrypto.randomBytes(16)
        let handshake1URL = try requestURL(path: "/app/handshake1")
        let handshake1Response = try await post(url: handshake1URL, body: localSeed, headers: [:])
        guard handshake1Response.statusCode == 200 else {
            throw TapoTransportError.transport("Device responded with HTTP \(handshake1Response.statusCode) to KLAP handshake1")
        }
        guard handshake1Response.body.count == 48 else {
            throw TapoTransportError.invalidResponse("KLAP handshake1 response has unexpected length \(handshake1Response.body.count)")
        }
        let remoteSeed = handshake1Response.body.prefix(16)
        let serverHash = handshake1Response.body.suffix(32)

        var selectedAuthHash = authHash
        let expected = KlapAuthentication.handshake1Hash(localSeed: localSeed, remoteSeed: remoteSeed, authHash: selectedAuthHash, version: version)
        if expected != serverHash {
            var matched = false
            for fallback in fallbackCredentials() {
                let candidate = KlapAuthentication.authHash(credentials: fallback, version: version)
                if KlapAuthentication.handshake1Hash(localSeed: localSeed, remoteSeed: remoteSeed, authHash: candidate, version: version) == serverHash {
                    selectedAuthHash = candidate
                    authHash = candidate
                    matched = true
                    break
                }
            }
            guard matched else {
                throw TapoTransportError.authentication(code: nil, message: "Device response did not match the supplied or known TP-Link credential hashes")
            }
        }

        let cookies = TapoHTTP.cookies(from: handshake1Response.headers)
        if let sessionID = cookies["TP_SESSIONID"] ?? cookies["SESSIONID"] {
            sessionCookie = ["TP_SESSIONID": sessionID]
        }
        let timeoutSeconds = cookies["TIMEOUT"].flatMap(TimeInterval.init) ?? 86400
        sessionExpiresAt = Date().addingTimeInterval(timeoutSeconds - 1200)

        let handshake2Payload = KlapAuthentication.handshake2Hash(localSeed: localSeed, remoteSeed: remoteSeed, authHash: selectedAuthHash, version: version)
        var headers: [String: String] = [:]
        if let cookie = TapoHTTP.cookieHeader(sessionCookie) {
            headers["cookie"] = cookie
        }
        let handshake2Response = try await post(url: try requestURL(path: "/app/handshake2"), body: handshake2Payload, headers: headers)
        guard handshake2Response.statusCode == 200 else {
            throw TapoTransportError.transport("Device responded with HTTP \(handshake2Response.statusCode) to KLAP handshake2")
        }

        session = KlapEncryptionSession(localSeed: localSeed, remoteSeed: remoteSeed, authHash: selectedAuthHash)
        handshakeDone = true
    }

    private func fallbackCredentials() -> [TapoCredentials] {
        var candidates: [TapoCredentials] = []
        let setupPassword = TapoCredentials.kasa.password
        let trimmed = credentials.username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for username in [credentials.username, trimmed] where !username.isEmpty {
            let candidate = TapoCredentials(username: username, password: setupPassword)
            if candidate != credentials && !candidates.contains(candidate) {
                candidates.append(candidate)
            }
        }
        for candidate in [.kasa, .kasaCamera, .tapo, .tapoCamera, .tapoCameraLV3, .blank] as [TapoCredentials] {
            if candidate != credentials && !candidates.contains(candidate) {
                candidates.append(candidate)
            }
        }
        return candidates
    }

    private func requestURL(path: String, query: [URLQueryItem] = []) throws -> URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        components.path = path
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else {
            throw TapoTransportError.transport("Unable to construct URL for \(host)")
        }
        return url
    }

    private func post(url: URL, body: Data, headers: [String: String]) async throws -> HTTPResponse {
        do {
            return try await httpClient.send(HTTPRequest(url: url, method: .post, headers: headers, body: body, timeoutInterval: timeout))
        } catch HTTPClientError.timeout(let message) {
            throw TapoTransportError.timeout(message)
        } catch {
            throw TapoTransportError.transport(String(describing: error))
        }
    }
}
