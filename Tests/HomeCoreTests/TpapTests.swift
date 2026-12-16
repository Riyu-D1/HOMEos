import BigInt
import CryptoKit
import Foundation
import Testing
@testable import HomeCore

/// Known-answer vectors come from RFC 9383 and the MIT-licensed
/// mihai-dinculescu/tapo client tests (commit d97dc99).
struct TpapCryptoTests {
    private func scalar(_ hex: String) -> BigUInt { BigUInt(hex, radix: 16)! % P256Point.order }

    @Test func spake2PlusProverMatchesTheRFC9383Vector() throws {
        let proof = try TpapSpake2p.prove(
            w0: scalar("bb8e1bbcf3c48f62c08db243652ae55d3e5586053fca77102994f23ad95491b3"),
            w1: scalar("7e945f34d78785b8a3ef44d0df5a1a97d6b3b460409a345ca7830387a74b1dba"),
            x: scalar("d1232c8e8693d02368976c174e2088851b8365d0d79a9eee709c6a05a2fad539"),
            context: Data("SPAKE2+-P256-SHA256-HKDF-SHA256-HMAC-SHA256 Test Vectors".utf8),
            proverIdentity: Data("client".utf8),
            verifierIdentity: Data("server".utf8),
            verifierShare: Data(hexString: "04c0f65da0d11927bdf5d560c69e1d7d939a05b0e88291887d679fcadea75810fb5cc1ca7494db39e82ff2f50665255d76173e09986ab46742c798a9a68437b048")!
        )
        #expect(proof.share.hexString == "04ef3bd051bf78a2234ec0df197f7828060fe9856503579bb1733009042c15c0c1de127727f418b5966afadfdd95a6e4591d171056b333dab97a79c7193e341727")
        #expect(proof.confirm.hexString == "926cc713504b9b4d76c9162ded04b5493e89109f6d89462cd33adc46fda27527")
        #expect(proof.sharedKey.hexString == "0c5f8ccd1413423a54f6c1fb26ff01534a87f893779c6e68666d772bfd91f3e7")
        #expect(proof.verify(deviceConfirm: Data(hexString: "9747bcc4f8fe9f63defee53ac9b07876d907d55047e6ff2def2e7529089d3e68")!))
        #expect(!proof.verify(deviceConfirm: proof.confirm))
    }

    @Test func passwordDerivationReducesBothPBKDF2Halves() throws {
        let (w0, w1) = try TpapSpake2p.deriveW0W1(credential: "f3bbbd66a63d4bf1747940578ec3d0103530e21d", salt: Data("0123456789abcdef".utf8), iterations: 3000)
        #expect(P256Point.fixed32(w0).hexString == "f01588c03f935783a7c530a83ab1ade1a3261b13005521b6946dc5c7ad259f2c")
        #expect(P256Point.fixed32(w1).hexString == "de9bd4a17ba3b23e2a26fbf5ae94010c68f5e0e34388fe6ec227fcb45bd0b42e")
    }

    @Test func proverRejectsOffCurveAndPasswordCancellingShares() throws {
        var offCurve = Data([0x04])
        offCurve.append(Data(repeating: 0x01, count: 64))
        #expect(throws: TapoTransportError.self) {
            try TpapSpake2p.prove(credential: "credential", salt: Data(count: 16), iterations: 1, userRandom: Data(count: 32), deviceRandom: Data(count: 32), deviceShare: offCurve)
        }
        let (w0, _) = try TpapSpake2p.deriveW0W1(credential: "credential", salt: Data(count: 16), iterations: 1)
        let cancelling = (TpapSpake2p.n * w0).uncompressed
        #expect(throws: TapoTransportError.self) {
            try TpapSpake2p.prove(credential: "credential", salt: Data(count: 16), iterations: 1, userRandom: Data(count: 32), deviceRandom: Data(count: 32), deviceShare: cancelling)
        }
    }

    @Test func passwordTransformsFollowExtraCryptAndFailClosed() throws {
        func shadow(_ id: Int) -> JSONValue {
            .object(["type": .string("password_shadow"), "params": .object(["passwd_id": .number(Double(id))])])
        }
        #expect(try TpapSpake2p.credential(password: "hunter2", extraCrypt: shadow(2)) == "f3bbbd66a63d4bf1747940578ec3d0103530e21d")
        #expect(try TpapSpake2p.credential(password: "hunter2", extraCrypt: shadow(4)) == "hunter2")
        for unsupported in [nil, shadow(3), shadow(5)] {
            #expect(throws: TapoTransportError.self) { try TpapSpake2p.credential(password: "hunter2", extraCrypt: unsupported) }
        }
    }

    @Test func aesCCMSessionCipherMatchesKnownAnswerAndRejectsTampering() throws {
        let cipher = TpapCipher(sharedKey: Data(0..<32))
        let message = Data(#"{"method":"get_device_info"}"#.utf8)
        let body = try cipher.encrypt(message, sequence: 0x01020304)
        #expect(body.hexString == "01020304c0331c1c36a5df4ce0c68e5a27b2667ebf842dc994a3fd24b9e860a60fab76d4b66b9b669d95cca10c012f13")
        #expect(try cipher.decrypt(body, sequence: 0x01020304) == message)
        #expect(throws: TapoTransportError.self) { try cipher.decrypt(body, sequence: 0x01020305) }
        var tampered = body
        tampered[10] ^= 0x01
        #expect(throws: TapoTransportError.self) { try cipher.decrypt(tampered, sequence: 0x01020304) }
        #expect(throws: TapoTransportError.self) { try cipher.decrypt(Data(count: 19), sequence: 0) }
    }

    @Test func discoveryAnnouncingTPAPSelectsTheTPAPTransportInfo() throws {
        let payload = #"{"result":{"device_type":"SMART.TAPOBULB","device_model":"L900-5","ip":"192.0.2.10","mac":"AA-BB-CC-DD-EE-FF","mgt_encrypt_schm":{"is_support_https":false,"encrypt_type":"TPAP","http_port":80,"lv":2},"tpap":{"tls":0,"dac":0,"noc":0,"pake":[2],"port":80}},"error_code":0}"#
        let datagram = Data(count: 16) + Data(payload.utf8)
        let device = try TapoDiscoveryService.parseResponse(datagram, host: "192.0.2.10", port: 20002, keyPair: TapoRSAKeyPair.generate(bits: 1024))
        #expect(device.encryptionType == .tpap)
        #expect(device.tpap == TapoTPAPInfo(tls: 0, port: 80, pake: [2]))
    }
}

/// A fixture TPAP device: the SPAKE2+ verifier side and the AES-CCM session.
actor TpapFixtureDevice {
    enum Behaviour { case normal, attemptsLimit, forgedConfirm }

    let password: String
    let behaviour: Behaviour
    private let salt = Data("fixture-salt-001".utf8)
    private let iterations = 1000
    private let deviceRandom = Data(repeating: 0x5A, count: 32)
    private let y = BigUInt(7_654_321)
    private var userRandom = Data()
    private var cipher: TpapCipher?
    private(set) var subMethods: [String] = []
    private(set) var sessionRequests = 0

    init(password: String, behaviour: Behaviour = .normal) {
        self.password = password
        self.behaviour = behaviour
    }

    private var verifierW: (BigUInt, BigUInt) {
        // passwd_id 2: SHA-1 hex of the account password.
        try! TpapSpake2p.deriveW0W1(credential: TapoCrypto.sha1(Data(password.utf8)).hexString, salt: salt, iterations: iterations)
    }

    func handle(_ request: HTTPRequest) throws -> HTTPResponse {
        let path = request.url.path
        if path.hasSuffix("/ds") {
            sessionRequests += 1
            guard path == "/stok=fixture-token/ds", let cipher, let body = request.body else { return Self.json(["error_code": .number(-2402)]) }
            let sequence = body.prefix(4).reduce(Int32(0)) { ($0 << 8) | Int32($1) }
            let plaintext = try cipher.decrypt(body, sequence: sequence)
            #expect(try JSONValue.decode(data: plaintext)["method"]?.stringValue == "get_device_info")
            let response = try JSONValue.object(["error_code": .number(0), "result": .object(["model": .string("L900-5")])]).encodedData()
            return HTTPResponse(statusCode: 200, headers: [:], body: try cipher.encrypt(response, sequence: sequence))
        }
        let json = try JSONValue.decode(data: request.body ?? Data())
        let params = json["params"]
        let subMethod = params?["sub_method"]?.stringValue ?? ""
        subMethods.append(subMethod)
        switch subMethod {
        case "pake_register":
            if behaviour == .attemptsLimit { return Self.json(["error_code": .number(-2101)]) }
            #expect(params?["passcode_type"]?.stringValue == "userpw")
            #expect(params?["username"]?.stringValue == TapoCrypto.md5(Data("admin".utf8)).hexString)
            userRandom = Data(base64Encoded: params?["user_random"]?.stringValue ?? "") ?? Data()
            let share = P256Point.generator * y + TpapSpake2p.n * verifierW.0
            return Self.json(["error_code": .number(0), "result": .object([
                "dev_random": .string(deviceRandom.base64EncodedString()),
                "dev_salt": .string(salt.base64EncodedString()),
                "dev_share": .string(share.uncompressed.base64EncodedString()),
                "cipher_suites": .number(1),
                "iterations": .number(Double(iterations)),
                "encryption": .string("aes_128_ccm"),
                "extra_crypt": .object(["type": .string("password_shadow"), "params": .object(["passwd_id": .number(2)])])
            ])])
        case "pake_share":
            let (w0, w1) = verifierW
            guard let userShare = Data(base64Encoded: params?["user_share"]?.stringValue ?? ""),
                  let userConfirm = Data(base64Encoded: params?["user_confirm"]?.stringValue ?? ""),
                  let x = P256Point(sec1: userShare) else { return Self.json(["error_code": .number(-1003)]) }
            let deviceShare = P256Point.generator * y + TpapSpake2p.n * w0
            let z = (x - TpapSpake2p.m * w0) * y
            let v = (P256Point.generator * w1) * y
            var transcript = Data()
            let context = TapoCrypto.sha256(Data("PAKE V1".utf8) + userRandom + deviceRandom)
            for item in [context, Data(), Data(), TpapSpake2p.m.uncompressed, TpapSpake2p.n.uncompressed, x.uncompressed, deviceShare.uncompressed, z.uncompressed, v.uncompressed, P256Point.fixed32(w0)] {
                withUnsafeBytes(of: UInt64(item.count).littleEndian) { transcript.append(contentsOf: $0) }
                transcript.append(item)
            }
            let mainKey = TapoCrypto.sha256(transcript)
            let confirmKeys = TpapSpake2p.hkdf(mainKey, salt: Data(), info: "ConfirmationKeys", length: 64)
            guard HMAC<SHA256>.isValidAuthenticationCode(userConfirm, authenticating: deviceShare.uncompressed, using: SymmetricKey(data: confirmKeys.prefix(32))) else {
                return Self.json(["error_code": .number(-2203)])
            }
            var deviceConfirm = Data(HMAC<SHA256>.authenticationCode(for: x.uncompressed, using: SymmetricKey(data: confirmKeys.suffix(32))))
            if behaviour == .forgedConfirm { deviceConfirm[0] ^= 0xFF }
            cipher = TpapCipher(sharedKey: TpapSpake2p.hkdf(mainKey, salt: Data(), info: "SharedKey", length: 32))
            return Self.json(["error_code": .number(0), "result": .object([
                "dev_confirm": .string(deviceConfirm.base64EncodedString()),
                "stok": .string("fixture-token"),
                "start_seq": .number(41)
            ])])
        default:
            return Self.json(["error_code": .number(-1)])
        }
    }

    private static func json(_ object: [String: JSONValue]) -> HTTPResponse {
        HTTPResponse(statusCode: 200, headers: [:], body: (try? JSONValue.object(object).encodedData()) ?? Data())
    }
}

struct TpapTransportTests {

    private func transport(device: TpapFixtureDevice, password: String, info: TapoTPAPInfo? = TapoTPAPInfo(tls: 0, port: 80, pake: [2])) -> TpapTransport {
        let client = ScriptedHTTPClient { request in try await device.handle(request) }
        return TpapTransport(host: "192.0.2.10", info: info, credentials: TapoCredentials(username: "owner@example.com", password: password), httpClient: client)
    }

    @Test func fixtureHandshakeEstablishesAnEncryptedSession() async throws {
        let device = TpapFixtureDevice(password: "correct-password")
        let transport = transport(device: device, password: "correct-password")
        let first = try await transport.send(#"{"method":"get_device_info"}"#)
        let second = try await transport.send(#"{"method":"get_device_info"}"#)
        #expect(first["result"]?["model"]?.stringValue == "L900-5")
        #expect(second["error_code"]?.intValue == 0)
        #expect(await device.subMethods == ["pake_register", "pake_share"])
        #expect(await device.sessionRequests == 2)
    }

    @Test func wrongPasswordFailsClosedWithoutRetrying() async throws {
        let device = TpapFixtureDevice(password: "correct-password")
        let transport = transport(device: device, password: "wrong-password")
        await expectAuthenticationFailure { _ = try await transport.send(#"{"method":"get_device_info"}"#) }
        #expect(await device.subMethods == ["pake_register", "pake_share"])
        #expect(await device.sessionRequests == 0)
    }

    @Test func lockedOutDeviceAndForgedDeviceConfirmationAreAuthenticationFailures() async throws {
        let locked = TpapFixtureDevice(password: "pw", behaviour: .attemptsLimit)
        await expectAuthenticationFailure { _ = try await transport(device: locked, password: "pw").send("{}") }
        #expect(await locked.subMethods == ["pake_register"])

        let forged = TpapFixtureDevice(password: "pw", behaviour: .forgedConfirm)
        await expectAuthenticationFailure { _ = try await transport(device: forged, password: "pw").send("{}") }
        #expect(await forged.sessionRequests == 0)
    }

    @Test func unsupportedTPAPModesAreRefusedBeforeAnyLoginRequest() async throws {
        for unsupported in [TapoTPAPInfo(tls: 1, port: 443, pake: [2]), TapoTPAPInfo(tls: 0, port: 80, pake: [0]), TapoTPAPInfo(tls: 0, port: 80, pake: [0, 2])] {
            let device = TpapFixtureDevice(password: "pw")
            do {
                _ = try await transport(device: device, password: "pw", info: unsupported).send("{}")
                Issue.record("TPAP mode \(unsupported) was not refused")
            } catch TapoTransportError.unsupported {
            } catch {
                Issue.record("Unexpected error \(error)")
            }
            #expect(await device.subMethods.isEmpty)
        }
    }

    private func expectAuthenticationFailure(_ body: () async throws -> Void) async {
        do {
            try await body()
            Issue.record("Expected a TPAP authentication failure")
        } catch TapoTransportError.authentication {
        } catch {
            Issue.record("Unexpected error \(error)")
        }
    }
}
