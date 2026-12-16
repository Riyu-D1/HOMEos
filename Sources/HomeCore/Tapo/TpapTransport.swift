import Foundation

/// What a device in TPAP mode announces in discovery (`result.tpap`) or in
/// answer to `login`/`discover`.
public struct TapoTPAPInfo: Hashable, Sendable {
    public var tls: Int
    public var port: Int
    public var pake: [Int]

    public init(tls: Int, port: Int, pake: [Int]) {
        self.tls = tls
        self.port = port
        self.pake = pake
    }

    init?(announcement: JSONValue?) {
        guard let announcement, announcement.objectValue != nil, let port = announcement["port"]?.intValue else { return nil }
        self.init(
            tls: announcement["tls"]?.intValue ?? 0,
            port: port,
            pake: announcement["pake"]?.arrayValue?.compactMap(\.intValue) ?? []
        )
    }
}

/// Tapo TPAP transport: SPAKE2+ login (`pake_register`/`pake_share`), then
/// AES-128-CCM requests to `/stok=<token>/ds`. Ported from the MIT-licensed
/// mihai-dinculescu/tapo client (`tpap_protocol.rs`, commit d97dc99).
///
/// Fail-closed rules: only the owner's account password is used (PAKE type 2,
/// never a setup-mode default passcode), any unknown cipher suite, password
/// transform or TLS mode is refused, and a rejected login is surfaced as an
/// authentication error without retrying, because TPAP devices lock out
/// after repeated failures (`TPAP_AUTH_ATTEMPTS_LIMIT`).
actor TpapTransport: TapoTransport {
    static let cipherSuite = 1
    static let encryption = "aes_128_ccm"
    static let maxIterations = 100_000

    let host: String
    private var info: TapoTPAPInfo?
    private let credentials: TapoCredentials
    private let httpClient: any HTTPClient
    private let timeout: TimeInterval
    private var session: (url: URL, cipher: TpapCipher)?
    private var sequence: Int32 = 0

    init(host: String, info: TapoTPAPInfo?, credentials: TapoCredentials, httpClient: any HTTPClient, timeout: TimeInterval = 5) {
        self.host = host
        self.info = info
        self.credentials = credentials
        self.httpClient = httpClient
        self.timeout = timeout
    }

    func send(_ plaintext: String) async throws -> JSONValue {
        if session == nil {
            try await handshake()
        }
        guard let session else {
            throw TapoTransportError.invalidResponse("TPAP handshake did not create a session")
        }
        let requestSequence = sequence
        sequence &+= 1
        let payload = try session.cipher.encrypt(Data(plaintext.utf8), sequence: requestSequence)
        let response = try await post(session.url, body: payload, contentType: "application/octet-stream")
        guard response.statusCode == 200 else {
            self.session = nil
            throw TapoTransportError.retryable("Device responded with HTTP \(response.statusCode) to TPAP request; session invalidated")
        }
        let decrypted: Data
        do {
            decrypted = try session.cipher.decrypt(response.body, sequence: requestSequence)
        } catch {
            // A plaintext error body means the device dropped the session.
            if let code = (try? JSONValue.decode(data: response.body))?["error_code"]?.intValue, code != 0 {
                self.session = nil
                throw TapoTransportError.retryable("TPAP session rejected with error code \(code)")
            }
            throw error
        }
        return try JSONValue.decode(data: decrypted)
    }

    func reset() async {
        session = nil
    }

    private func handshake() async throws {
        session = nil
        let info = try await resolvedInfo()
        guard info.tls == 0 else {
            throw TapoTransportError.unsupported("TPAP over TLS (tls=\(info.tls)) is not supported")
        }
        guard info.pake.contains(2), !info.pake.contains(0) else {
            throw TapoTransportError.unsupported("TPAP passcode types \(info.pake) are not supported; only the account password (2) is")
        }
        guard let baseURL = URL(string: "http://\(host):\(info.port)") else {
            throw TapoTransportError.transport("Unable to construct TPAP URL for \(host)")
        }

        let userRandom = TapoCrypto.randomBytes(32)
        let register = try await login(baseURL, subMethod: "pake_register", params: [
            "username": .string(TapoCrypto.md5(Data("admin".utf8)).hexString),
            "user_random": .string(userRandom.base64EncodedString()),
            "cipher_suites": .array([.number(Double(Self.cipherSuite))]),
            "encryption": .array([.string(Self.encryption)]),
            "passcode_type": .string("userpw")
        ])
        guard register["cipher_suites"]?.intValue == Self.cipherSuite, register["encryption"]?.stringValue == Self.encryption else {
            throw TapoTransportError.unsupported("TPAP device chose an unsupported cipher suite or encryption")
        }
        guard let iterations = register["iterations"]?.intValue, (1...Self.maxIterations).contains(iterations) else {
            throw TapoTransportError.invalidResponse("TPAP PBKDF2 iteration count is outside 1...\(Self.maxIterations)")
        }
        let deviceRandom = try Self.base64(register, "dev_random")
        guard deviceRandom.count == 32 else {
            throw TapoTransportError.invalidResponse("TPAP dev_random is not 32 bytes")
        }
        let credential = try TpapSpake2p.credential(password: credentials.password, extraCrypt: register["extra_crypt"])
        let proof = try TpapSpake2p.prove(
            credential: credential,
            salt: try Self.base64(register, "dev_salt"),
            iterations: iterations,
            userRandom: userRandom,
            deviceRandom: deviceRandom,
            deviceShare: try Self.base64(register, "dev_share")
        )

        let share = try await login(baseURL, subMethod: "pake_share", params: [
            "user_share": .string(proof.share.base64EncodedString()),
            "user_confirm": .string(proof.confirm.base64EncodedString())
        ], sessionExpiredMeansCredentials: true)
        guard proof.verify(deviceConfirm: try Self.base64(share, "dev_confirm")) else {
            throw TapoTransportError.authentication(code: nil, message: "TPAP device confirmation did not match the supplied TP-Link credentials")
        }
        guard let token = share["stok"]?.stringValue, let startSequence = share["start_seq"]?.intValue,
              let startSequence32 = Int32(exactly: startSequence),
              let token = token.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "\(baseURL.absoluteString)/stok=\(token)/ds") else {
            throw TapoTransportError.invalidResponse("TPAP pake_share did not return a usable token and start sequence")
        }
        sequence = startSequence32
        session = (url, TpapCipher(sharedKey: proof.sharedKey))
    }

    private func resolvedInfo() async throws -> TapoTPAPInfo {
        if let info { return info }
        // Announced TPAP without its `tpap` object: ask the device directly.
        guard let url = URL(string: "http://\(host):80/") else {
            throw TapoTransportError.transport("Unable to construct TPAP discover URL for \(host)")
        }
        let body = try JSONValue.object(["method": .string("login"), "params": .object(["sub_method": .string("discover")])]).encodedData()
        let response = try await post(url, body: body, contentType: "application/json")
        let json = try? JSONValue.decode(data: response.body)
        if let code = json?["error_code"]?.intValue, code == TapoSmartErrorCode.tpapAuthAttemptsLimit {
            throw TapoTransportError.authentication(code: code, message: "TPAP device is locked after too many failed logins")
        }
        guard response.statusCode == 200, json?["error_code"]?.intValue == 0,
              let discovered = TapoTPAPInfo(announcement: json?["result"]?["tpap"]) else {
            throw TapoTransportError.unsupported("Tapo device at \(host) did not describe its TPAP login")
        }
        info = discovered
        return discovered
    }

    private func login(_ baseURL: URL, subMethod: String, params: [String: JSONValue], sessionExpiredMeansCredentials: Bool = false) async throws -> JSONValue {
        var allParams = params
        allParams["sub_method"] = .string(subMethod)
        let body = try JSONValue.object(["method": .string("login"), "params": .object(allParams)]).encodedData()
        guard let loginURL = URL(string: baseURL.absoluteString + "/") else {
            throw TapoTransportError.transport("Unable to construct TPAP login URL for \(host)")
        }
        let response = try await post(loginURL, body: body, contentType: "application/json")
        guard response.statusCode == 200 else {
            throw TapoTransportError.transport("Device responded with HTTP \(response.statusCode) to TPAP \(subMethod)")
        }
        let json = try JSONValue.decode(data: response.body)
        guard let code = json["error_code"]?.intValue else {
            throw TapoTransportError.invalidResponse("TPAP \(subMethod): missing error_code")
        }
        if code == TapoSmartErrorCode.tpapCredentials || code == TapoSmartErrorCode.tpapAuthAttemptsLimit
            || (sessionExpiredMeansCredentials && code == TapoSmartErrorCode.sessionExpired) {
            throw TapoTransportError.authentication(code: code, message: "TPAP \(subMethod) rejected the supplied TP-Link credentials (error code \(code))")
        }
        if let error = TapoTransportErrorMapper.error(for: code, context: "TPAP \(subMethod)") {
            throw error
        }
        guard let result = json["result"], result.objectValue != nil else {
            throw TapoTransportError.invalidResponse("TPAP \(subMethod): missing result")
        }
        return result
    }

    private func post(_ url: URL, body: Data, contentType: String) async throws -> HTTPResponse {
        do {
            return try await httpClient.send(HTTPRequest(url: url, method: .post, headers: ["content-type": contentType], body: body, timeoutInterval: timeout))
        } catch HTTPClientError.timeout(let message) {
            throw TapoTransportError.timeout(message)
        } catch {
            throw TapoTransportError.transport(String(describing: error))
        }
    }

    private static func base64(_ json: JSONValue, _ field: String) throws -> Data {
        guard let string = json[field]?.stringValue, let data = Data(base64Encoded: string) else {
            throw TapoTransportError.invalidResponse("TPAP `\(field)` is missing or not base64")
        }
        return data
    }
}
