import Foundation

struct AesEncryptionSession: Sendable {
    let key: Data
    let iv: Data

    init(keyAndIV: Data) throws {
        guard keyAndIV.count >= 32 else {
            throw TapoCryptoError.invalidKeyMaterial
        }
        key = keyAndIV.prefix(16)
        iv = keyAndIV.dropFirst(16).prefix(16)
    }

    func encrypt(_ plaintext: Data) throws -> Data {
        let ciphertext = try TapoCrypto.aesCBCEncrypt(plaintext, key: key, iv: iv)
        return ciphertext.base64EncodedData()
    }

    func decrypt(_ encodedCiphertext: Data) throws -> Data {
        guard let ciphertext = Data(base64Encoded: encodedCiphertext) else {
            throw TapoTransportError.invalidResponse("AES response is not valid base64")
        }
        return try TapoCrypto.aesCBCDecrypt(ciphertext, key: key, iv: iv)
    }
}

actor AesTransport: TapoTransport {
    enum State: Sendable {
        case handshakeRequired
        case loginRequired
        case established
    }

    let host: String
    private let port: Int
    private let loginVersion: Int
    private let credentials: TapoCredentials
    private let httpClient: any HTTPClient
    private let timeout: TimeInterval

    private var keyPair: TapoRSAKeyPair?
    private var encryptionSession: AesEncryptionSession?
    private var state: State = .handshakeRequired
    private var token: String?
    private var sessionCookie: [String: String] = [:]
    private var sessionExpiresAt: Date?
    private var triedDefaultTapoLogin = false

    init(host: String, port: Int = 80, loginVersion: Int = 1, credentials: TapoCredentials, httpClient: any HTTPClient, timeout: TimeInterval = 5) {
        self.host = host
        self.port = port
        self.loginVersion = loginVersion
        self.credentials = credentials
        self.httpClient = httpClient
        self.timeout = timeout
    }

    func send(_ plaintext: String) async throws -> JSONValue {
        if state == .handshakeRequired || sessionExpiresAt.map({ $0 <= Date() }) ?? true {
            try await performHandshake()
        }
        if state != .established {
            try await performLogin()
        }
        return try await sendSecurePassthrough(plaintext)
    }

    func reset() async {
        state = .handshakeRequired
        token = nil
        encryptionSession = nil
        sessionCookie = [:]
        sessionExpiresAt = nil
        triedDefaultTapoLogin = false
    }

    private func performHandshake() async throws {
        #if canImport(Security)
        if keyPair == nil {
            keyPair = try TapoRSAKeyPair.generate(bits: 1024)
        }
        guard let keyPair else {
            throw TapoTransportError.transport("RSA key pair unavailable")
        }
        token = nil
        sessionExpiresAt = nil
        sessionCookie = [:]

        let publicKey = try keyPair.publicKeyPEM()
        let request = JSONValue.object([
            "method": .string("handshake"),
            "params": .object(["key": .string(publicKey)])
        ])
        let body = try request.encodedData()
        var headers = commonHeaders()
        headers["content-length"] = "314"
        let response = try await post(url: try appURL(), body: body, headers: headers)
        guard response.statusCode == 200 else {
            throw TapoTransportError.transport("Device responded with HTTP \(response.statusCode) to AES handshake")
        }
        let json = try JSONValue.decode(data: response.body)
        try TapoTransportErrorMapper.validateResponse(json, context: "AES handshake")
        guard let encryptedKeyBase64 = json["result"]?["key"]?.stringValue,
              let encryptedKey = Data(base64Encoded: encryptedKeyBase64) else {
            throw TapoTransportError.invalidResponse("AES handshake response did not contain a key")
        }

        let keyAndIV = try keyPair.decryptPKCS1(encryptedKey)
        encryptionSession = try AesEncryptionSession(keyAndIV: keyAndIV)
        let cookies = TapoHTTP.cookies(from: response.headers)
        if let sessionID = cookies["TP_SESSIONID"] ?? cookies["SESSIONID"] {
            sessionCookie = ["TP_SESSIONID": sessionID]
        }
        let timeoutSeconds = cookies["TIMEOUT"].flatMap(TimeInterval.init) ?? 86400
        sessionExpiresAt = Date().addingTimeInterval(timeoutSeconds - 1200)
        state = .loginRequired
        #else
        throw TapoTransportError.unsupported("RSA key generation requires Security.framework")
        #endif
    }

    private func performLogin() async throws {
        do {
            try await tryLogin(credentials)
        } catch TapoTransportError.authentication(let code, _) {
            guard code == TapoSmartErrorCode.loginError, !triedDefaultTapoLogin else {
                throw TapoTransportError.authentication(code: code, message: "AES login failed")
            }
            triedDefaultTapoLogin = true
            try await performHandshake()
            try await tryLogin(.tapo)
        }
    }

    private func tryLogin(_ credentials: TapoCredentials) async throws {
        let usernameDigest = TapoCrypto.sha1(Data(credentials.username.utf8)).hexString
        let username = Data(usernameDigest.utf8).base64EncodedString()
        let password: String
        let passwordField: String
        if loginVersion == 2 {
            password = Data(TapoCrypto.sha1(Data(credentials.password.utf8)).hexString.utf8).base64EncodedString()
            passwordField = "password2"
        } else {
            password = Data(credentials.password.utf8).base64EncodedString()
            passwordField = "password"
        }

        let request = JSONValue.object([
            "method": .string("login_device"),
            "params": .object([
                "username": .string(username),
                passwordField: .string(password)
            ]),
            "request_time_milis": .number((Date().timeIntervalSince1970 * 1000).rounded())
        ])
        let plaintext = try request.encodedString()
        let response = try await sendSecurePassthrough(plaintext)
        try TapoTransportErrorMapper.validateResponse(response, context: "AES login")
        guard let token = response["result"]?["token"]?.stringValue else {
            throw TapoTransportError.invalidResponse("AES login response did not contain a token")
        }
        self.token = token
        state = .established
    }

    private func sendSecurePassthrough(_ plaintext: String) async throws -> JSONValue {
        guard let encryptionSession else {
            throw TapoTransportError.invalidResponse("AES encryption session unavailable")
        }
        let encryptedPayload = try encryptionSession.encrypt(Data(plaintext.utf8))
        let request = JSONValue.object([
            "method": .string("securePassthrough"),
            "params": .object(["request": .string(String(data: encryptedPayload, encoding: .utf8) ?? "")])
        ])
        var url = try appURL()
        if state == .established, let token {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.queryItems = [URLQueryItem(name: "token", value: token)]
            if let tokenURL = components?.url {
                url = tokenURL
            }
        }
        let response = try await post(url: url, body: request.encodedData(), headers: commonHeaders())
        guard response.statusCode == 200 else {
            throw TapoTransportError.transport("Device responded with HTTP \(response.statusCode) to securePassthrough")
        }
        let outer = try JSONValue.decode(data: response.body)
        try TapoTransportErrorMapper.validateResponse(outer, context: "securePassthrough")
        guard let encryptedResponse = outer["result"]?["response"]?.stringValue else {
            throw TapoTransportError.invalidResponse("securePassthrough response did not contain encrypted response data")
        }
        do {
            let decrypted = try encryptionSession.decrypt(Data(encryptedResponse.utf8))
            guard let text = String(data: decrypted, encoding: .utf8) else {
                throw TapoCryptoError.invalidUTF8
            }
            return try JSONValue.decode(string: text)
        } catch {
            if let plaintextResponse = try? JSONValue.decode(string: encryptedResponse) {
                return plaintextResponse
            }
            throw error
        }
    }

    private func commonHeaders() -> [String: String] {
        [
            "content-type": "application/json",
            "requestByApp": "true",
            "accept": "application/json"
        ]
    }

    private func appURL() throws -> URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        components.path = "/app"
        guard let url = components.url else {
            throw TapoTransportError.transport("Unable to construct AES URL for \(host)")
        }
        return url
    }

    private func post(url: URL, body: Data, headers: [String: String]) async throws -> HTTPResponse {
        var finalHeaders = headers
        if let cookie = TapoHTTP.cookieHeader(sessionCookie) {
            finalHeaders["cookie"] = cookie
        }
        do {
            return try await httpClient.send(HTTPRequest(url: url, method: .post, headers: finalHeaders, body: body, timeoutInterval: timeout))
        } catch HTTPClientError.timeout(let message) {
            throw TapoTransportError.timeout(message)
        } catch {
            throw TapoTransportError.transport(String(describing: error))
        }
    }
}
