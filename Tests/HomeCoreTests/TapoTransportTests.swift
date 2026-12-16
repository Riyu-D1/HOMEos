import Foundation
import Testing
@testable import HomeCore

actor ScriptedHTTPClient: HTTPClient {
    private let handler: @Sendable (HTTPRequest) async throws -> HTTPResponse
    private var recordedRequests: [HTTPRequest] = []

    init(handler: @escaping @Sendable (HTTPRequest) async throws -> HTTPResponse) {
        self.handler = handler
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        recordedRequests.append(request)
        return try await handler(request)
    }

    func requests() -> [HTTPRequest] {
        recordedRequests
    }
}

actor KlapFixtureServer {
    let version: KlapVersion
    let credentials: TapoCredentials
    let remoteSeed = Data(hexString: "101112131415161718191a1b1c1d1e1f")!
    private var encryptionSession: KlapEncryptionSession?
    private(set) var plaintextRequests: [String] = []

    init(version: KlapVersion, credentials: TapoCredentials) {
        self.version = version
        self.credentials = credentials
    }

    func handle(_ request: HTTPRequest) throws -> HTTPResponse {
        switch request.url.path {
        case "/app/handshake1":
            guard let localSeed = request.body, localSeed.count == 16 else {
                return HTTPResponse(statusCode: 400, headers: [:], body: Data())
            }
            let authHash = KlapAuthentication.authHash(credentials: credentials, version: version)
            let serverHash = KlapAuthentication.handshake1Hash(localSeed: localSeed, remoteSeed: remoteSeed, authHash: authHash, version: version)
            encryptionSession = KlapEncryptionSession(localSeed: localSeed, remoteSeed: remoteSeed, authHash: authHash)
            return HTTPResponse(
                statusCode: 200,
                headers: ["set-cookie": "TP_SESSIONID=fixture-session;TIMEOUT=86400"],
                body: remoteSeed + serverHash
            )
        case "/app/handshake2":
            guard let session = encryptionSession, let body = request.body, body.count == 32 else {
                return HTTPResponse(statusCode: 400, headers: [:], body: Data())
            }
            _ = session
            return HTTPResponse(statusCode: 200, headers: [:], body: Data())
        case "/app/request":
            guard var session = encryptionSession,
                  let body = request.body,
                  let sequenceString = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "seq" })?.value,
                  let sequence = Int32(sequenceString) else {
                return HTTPResponse(statusCode: 400, headers: [:], body: Data())
            }
            do {
                let plaintext = try session.decrypt(body, sequence: sequence)
                plaintextRequests.append(String(data: plaintext, encoding: .utf8) ?? "")
                let responseText = #"{"error_code":0,"result":{"ok":true}}"#
                let encrypted = try session.encrypt(Data(responseText.utf8))
                encryptionSession = session
                return HTTPResponse(statusCode: 200, headers: [:], body: encrypted.payload)
            } catch {
                return HTTPResponse(statusCode: 500, headers: [:], body: Data())
            }
        default:
            return HTTPResponse(statusCode: 404, headers: [:], body: Data())
        }
    }
}

struct TapoTransportTests {
    @Test func klapV1TransportPerformsHandshakeAndEncryptedRequest() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "correct horse battery staple")
        let server = KlapFixtureServer(version: .v1, credentials: credentials)
        let client = ScriptedHTTPClient { request in
            try await server.handle(request)
        }
        let transport = KlapTransport(host: "192.0.2.10", version: .v1, credentials: credentials, httpClient: client)

        let response = try await transport.send(#"{"method":"get_device_info"}"#)
        #expect(response["error_code"]?.intValue == 0)
        #expect(response["result"]?["ok"]?.boolValue == true)

        let requests = await client.requests()
        #expect(requests.map(\.url.path) == ["/app/handshake1", "/app/handshake2", "/app/request"])
        let plaintext = await server.plaintextRequests
        #expect(plaintext == [#"{"method":"get_device_info"}"#])
        #expect(requests.last?.url.query?.contains("seq=") == true)
    }

    @Test func klapV2TransportPerformsHandshakeAndEncryptedRequest() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "correct horse battery staple")
        let server = KlapFixtureServer(version: .v2, credentials: credentials)
        let client = ScriptedHTTPClient { request in
            try await server.handle(request)
        }
        let transport = KlapTransport(host: "192.0.2.10", version: .v2, credentials: credentials, httpClient: client)

        let response = try await transport.send(#"{"method":"set_device_info","params":{"device_on":true}}"#)
        #expect(response["error_code"]?.intValue == 0)
        let plaintext = await server.plaintextRequests
        #expect(plaintext.count == 1)
        #expect(plaintext[0].contains("set_device_info"))
    }

    @Test(arguments: [
        TapoCredentials(username: "kasa@tp-link.net", password: "kasaSetup"),
        TapoCredentials(username: "test@tp-link.net", password: "test"),
        TapoCredentials(username: "fixture@example.com", password: "kasaSetup"),
        TapoCredentials(username: "admin", password: "admin"),
        TapoCredentials(username: "", password: "")
    ])
    func klapRejectsDefaultCredentialDevicesWithOwnerCredentials(deviceCredentials: TapoCredentials) async throws {
        let server = KlapFixtureServer(version: .v2, credentials: deviceCredentials)
        let client = ScriptedHTTPClient { request in
            try await server.handle(request)
        }
        let transport = KlapTransport(host: "192.0.2.10", version: .v2, credentials: TapoCredentials(username: "fixture@example.com", password: "owner"), httpClient: client)

        await #expect(throws: TapoTransportError.self) {
            _ = try await transport.send(#"{"method":"get_device_info"}"#)
        }
        let requests = await client.requests()
        #expect(requests.map(\.url.path) == ["/app/handshake1"])
    }

    @Test func klapAuthenticationFailureDoesNotRetrySilently() async throws {
        let server = KlapFixtureServer(version: .v2, credentials: TapoCredentials(username: "fixture@example.com", password: "right"))
        let client = ScriptedHTTPClient { request in
            try await server.handle(request)
        }
        let transport = KlapTransport(host: "192.0.2.10", version: .v2, credentials: TapoCredentials(username: "fixture@example.com", password: "wrong"), httpClient: client)

        await #expect(throws: TapoTransportError.self) {
            _ = try await transport.send(#"{"method":"get_device_info"}"#)
        }
        let requests = await client.requests()
        #expect(requests.map(\.url.path) == ["/app/handshake1"])
    }
}

#if canImport(Security)
import Security

actor AesFixtureServer {
    let credentials: TapoCredentials
    let loginVersion: Int
    private let sessionKeyMaterial = Data((0..<32).map { UInt8($0) })
    private var encryptionSession: AesEncryptionSession?
    private var networkFailureEnabled = false
    private(set) var plaintextRequests: [String] = []
    private(set) var sawAuthenticatedToken = false

    init(credentials: TapoCredentials, loginVersion: Int) {
        self.credentials = credentials
        self.loginVersion = loginVersion
    }

    func setNetworkFailureEnabled(_ enabled: Bool) {
        networkFailureEnabled = enabled
    }

    func handle(_ request: HTTPRequest) throws -> HTTPResponse {
        if networkFailureEnabled {
            throw TapoTransportError.transport("fixture network unavailable")
        }
        if request.url.path != "/app" {
            return HTTPResponse(statusCode: 404, headers: [:], body: Data())
        }
        guard let body = request.body, let outer = try? JSONValue.decode(data: body) else {
            return HTTPResponse(statusCode: 400, headers: [:], body: Data())
        }

        if outer["method"]?.stringValue == "handshake" {
            guard let pem = outer["params"]?["key"]?.stringValue,
                  let publicKey = Self.publicKey(fromPEM: pem) else {
                return HTTPResponse(statusCode: 400, headers: [:], body: Data())
            }
            var error: Unmanaged<CFError>?
            guard let encrypted = SecKeyCreateEncryptedData(publicKey, .rsaEncryptionPKCS1, sessionKeyMaterial as CFData, &error) as Data? else {
                return HTTPResponse(statusCode: 500, headers: [:], body: Data())
            }
            encryptionSession = try? AesEncryptionSession(keyAndIV: sessionKeyMaterial)
            let response = JSONValue.object([
                "error_code": .number(0),
                "result": .object(["key": .string(encrypted.base64EncodedString())])
            ])
            return HTTPResponse(
                statusCode: 200,
                headers: ["set-cookie": "TP_SESSIONID=aes-fixture;TIMEOUT=86400"],
                body: (try? response.encodedData()) ?? Data()
            )
        }

        guard outer["method"]?.stringValue == "securePassthrough",
              let encodedRequest = outer["params"]?["request"]?.stringValue,
              let session = encryptionSession,
              let decrypted = try? session.decrypt(Data(encodedRequest.utf8)),
              let innerText = String(data: decrypted, encoding: .utf8),
              let inner = try? JSONValue.decode(string: innerText) else {
            return HTTPResponse(statusCode: 400, headers: [:], body: Data())
        }
        plaintextRequests.append(innerText)

        let innerResponse: JSONValue
        if inner["method"]?.stringValue == "login_device" {
            let expected = encodedCredentials(credentials)
            if inner["params"]?["username"]?.stringValue == expected.username,
               inner["params"]?[expected.passwordField]?.stringValue == expected.password {
                innerResponse = .object([
                    "error_code": .number(0),
                    "result": .object(["token": .string("fixture-token")])
                ])
            } else {
                innerResponse = .object(["error_code": .number(Double(TapoSmartErrorCode.loginError))])
            }
        } else {
            if URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "token" })?.value == "fixture-token" {
                sawAuthenticatedToken = true
            }
            innerResponse = .object([
                "error_code": .number(0),
                "result": .object(["ok": .bool(true)])
            ])
        }

        let encryptedResponse = try session.encrypt((try innerResponse.encodedString()).data(using: .utf8)!)
        let outerResponse = JSONValue.object([
            "error_code": .number(0),
            "result": .object(["response": .string(String(data: encryptedResponse, encoding: .utf8) ?? "")])
        ])
        return HTTPResponse(statusCode: 200, headers: [:], body: try outerResponse.encodedData())
    }

    private func encodedCredentials(_ credentials: TapoCredentials) -> (username: String, passwordField: String, password: String) {
        let usernameDigest = TapoCrypto.sha1(Data(credentials.username.utf8)).hexString
        let username = Data(usernameDigest.utf8).base64EncodedString()
        if loginVersion == 2 {
            let password = Data(TapoCrypto.sha1(Data(credentials.password.utf8)).hexString.utf8).base64EncodedString()
            return (username, "password2", password)
        }
        return (username, "password", Data(credentials.password.utf8).base64EncodedString())
    }

    private static func publicKey(fromPEM pem: String) -> SecKey? {
        let lines = pem.split(separator: "\n").map(String.init)
        guard lines.count >= 3 else { return nil }
        let base64 = lines.dropFirst().dropLast().joined()
        guard let spki = Data(base64Encoded: base64), let pkcs1 = extractPKCS1FromSPKI(spki) else { return nil }
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: 1024
        ]
        return SecKeyCreateWithData(pkcs1 as CFData, attributes as CFDictionary, nil)
    }

    private static func extractPKCS1FromSPKI(_ der: Data) -> Data? {
        var index = 0
        func readTLV() -> (tag: UInt8, value: Data)? {
            guard index < der.count else { return nil }
            let tag = der[index]
            index += 1
            guard index < der.count else { return nil }
            var length = Int(der[index])
            index += 1
            if length & 0x80 != 0 {
                let count = length & 0x7f
                guard count <= 2, index + count <= der.count else { return nil }
                length = 0
                for _ in 0..<count {
                    length = (length << 8) | Int(der[index])
                    index += 1
                }
            }
            guard index + length <= der.count else { return nil }
            let value = der[index..<(index + length)]
            index += length
            return (tag, Data(value))
        }
        guard let outer = readTLV(), outer.tag == 0x30 else { return nil }
        let savedIndex = index
        index = 0
        guard let outerAgain = readTLV(), outerAgain.tag == 0x30 else { return nil }
        _ = savedIndex
        let content = outerAgain.value
        guard content.count > 2 else { return nil }

        index = 0
        func readTLV(in data: Data) -> (tag: UInt8, value: Data)? {
            guard index < data.count else { return nil }
            let tag = data[index]
            index += 1
            var length = Int(data[index])
            index += 1
            if length & 0x80 != 0 {
                let count = length & 0x7f
                length = 0
                for _ in 0..<count {
                    length = (length << 8) | Int(data[index])
                    index += 1
                }
            }
            guard index + length <= data.count else { return nil }
            let value = data[index..<(index + length)]
            index += length
            return (tag, Data(value))
        }
        guard readTLV(in: content)?.tag == 0x30,
              let bitString = readTLV(in: content), bitString.tag == 0x03,
              bitString.value.count > 1, bitString.value[0] == 0 else {
            return nil
        }
        return bitString.value.dropFirst()
    }
}

extension TapoTransportTests {
    @Test func aesLoginSurvivesTransportFailureReset() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = AesFixtureServer(credentials: credentials, loginVersion: 1)
        let client = ScriptedHTTPClient { request in
            try await server.handle(request)
        }
        let transport = AesTransport(host: "192.0.2.11", loginVersion: 1, credentials: credentials, httpClient: client)
        let smartProtocol = TapoSmartProtocol(transport: transport)

        _ = try await smartProtocol.query(method: "get_device_info")
        #expect(await server.plaintextRequests.filter { $0.contains("login_device") }.count == 1)

        await server.setNetworkFailureEnabled(true)
        do {
            _ = try await smartProtocol.query(method: "get_device_info")
            Issue.record("AES query unexpectedly succeeded while the fixture network was unavailable")
        } catch TapoTransportError.transport {
        }

        await server.setNetworkFailureEnabled(false)
        _ = try await smartProtocol.query(method: "get_device_info")
        #expect(await server.plaintextRequests.filter { $0.contains("login_device") }.count == 2)
    }

    @Test func aesLoginFailsClosedWithoutDefaultCredentialRetry() async throws {
        // The device accepts only TP-Link's well-known test account. Wrong
        // owner credentials must be rejected, not silently swapped for it.
        let server = AesFixtureServer(credentials: TapoCredentials(username: "test@tp-link.net", password: "test"), loginVersion: 1)
        let client = ScriptedHTTPClient { request in
            try await server.handle(request)
        }
        let transport = AesTransport(
            host: "192.0.2.11",
            loginVersion: 1,
            credentials: TapoCredentials(username: "fixture@example.com", password: "wrong-password"),
            httpClient: client
        )

        await #expect(throws: TapoTransportError.self) {
            _ = try await transport.send(#"{"method":"get_device_info"}"#)
        }
        #expect(await server.plaintextRequests.filter { $0.contains("login_device") }.count == 1)
    }

    @Test func aesTransportPerformsHandshakeLoginAndAuthenticatedPassthrough() async throws {
        let credentials = TapoCredentials(username: "fixture@example.com", password: "tapo-password")
        let server = AesFixtureServer(credentials: credentials, loginVersion: 1)
        let client = ScriptedHTTPClient { request in
            try await server.handle(request)
        }
        let transport = AesTransport(host: "192.0.2.11", loginVersion: 1, credentials: credentials, httpClient: client)

        let response = try await transport.send(#"{"method":"get_device_info"}"#)
        #expect(response["error_code"]?.intValue == 0)
        #expect(response["result"]?["ok"]?.boolValue == true)
        #expect(await server.sawAuthenticatedToken)

        let requests = await client.requests()
        #expect(requests.count == 3)
        #expect(requests[0].headers["content-length"] == "314")
        #expect(requests[0].body?.count == 314)
        #expect(requests[2].url.query?.contains("token=fixture-token") == true)

        let plaintext = await server.plaintextRequests
        #expect(plaintext.count == 2)
        #expect(plaintext[0].contains("login_device"))
        #expect(plaintext[1].contains("get_device_info"))
    }
}
#endif
