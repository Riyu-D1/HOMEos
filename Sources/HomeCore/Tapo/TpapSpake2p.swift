import Foundation
import BigInt
import CryptoKit
import CommonCrypto

/// SPAKE2+ prover (RFC 9383, P-256/SHA-256/HKDF-SHA256/HMAC-SHA256) as used by
/// Tapo TPAP. Ported from the MIT-licensed mihai-dinculescu/tapo client
/// (`tpap_spake2p.rs`, commit d97dc99); see docs/licenses.md.
enum TpapSpake2p {
    // RFC 9383 P-256 `M` and `N`, compressed SEC1.
    static let m = P256Point(sec1: Data([0x02]) + P256Point.fixed32(BigUInt("886e2f97ace46e55ba9dd7242579f2993b64e16ef3dcab95afd497333d8fa12f", radix: 16)!))!
    static let n = P256Point(sec1: Data([0x03]) + P256Point.fixed32(BigUInt("d8bbd6c639c62937b04d997f38c3770719c629d7014d49a24b4f98baa1292b49", radix: 16)!))!

    struct Proof: Sendable {
        let share: Data
        let confirm: Data
        let sharedKey: Data
        let verifierConfirmKey: Data

        func verify(deviceConfirm: Data) -> Bool {
            HMAC<SHA256>.isValidAuthenticationCode(deviceConfirm, authenticating: share, using: SymmetricKey(data: verifierConfirmKey))
        }
    }

    /// The string that stands in for the password, chosen by the device's
    /// `extra_crypt`. Unknown or absent transforms fail closed.
    static func credential(password: String, extraCrypt: JSONValue?) throws -> String {
        guard let extraCrypt else {
            throw TapoTransportError.unsupported("TPAP device asked for no password transform")
        }
        let kind = extraCrypt["type"]?.stringValue
        let passwordID = extraCrypt["params"]?["passwd_id"]?.intValue
        switch (kind, passwordID) {
        case ("password_shadow", 2):
            return TapoCrypto.sha1(Data(password.utf8)).hexString
        case ("password_shadow", 4):
            return password
        default:
            throw TapoTransportError.unsupported("TPAP password transform \(kind ?? "nil")/\(passwordID.map(String.init) ?? "nil") is not supported")
        }
    }

    static func deriveW0W1(credential: String, salt: Data, iterations: Int) throws -> (BigUInt, BigUInt) {
        let key = try pbkdf2SHA256(password: Data(credential.utf8), salt: salt, iterations: iterations, length: 80)
        return (BigUInt(key.prefix(40)) % P256Point.order, BigUInt(key.suffix(40)) % P256Point.order)
    }

    static func prove(credential: String, salt: Data, iterations: Int, userRandom: Data, deviceRandom: Data, deviceShare: Data) throws -> Proof {
        let (w0, w1) = try deriveW0W1(credential: credential, salt: salt, iterations: iterations)
        let x = BigUInt(TapoCrypto.randomBytes(40)) % (P256Point.order - 1) + 1
        let context = TapoCrypto.sha256(Data("PAKE V1".utf8) + userRandom + deviceRandom)
        return try prove(w0: w0, w1: w1, x: x, context: context, proverIdentity: Data(), verifierIdentity: Data(), verifierShare: deviceShare)
    }

    static func prove(w0: BigUInt, w1: BigUInt, x: BigUInt, context: Data, proverIdentity: Data, verifierIdentity: Data, verifierShare: Data) throws -> Proof {
        let share = P256Point.generator * x + m * w0
        guard let verifierPoint = P256Point(sec1: verifierShare) else {
            throw TapoTransportError.authentication(code: nil, message: "TPAP device share is not a P-256 point")
        }
        let unmasked = verifierPoint - n * w0
        let z = unmasked * x
        let v = unmasked * w1
        guard !z.isIdentity, !v.isIdentity, !share.isIdentity else {
            throw TapoTransportError.authentication(code: nil, message: "TPAP device share does not yield a secret key")
        }
        let shareBytes = share.uncompressed
        let verifierBytes = verifierPoint.uncompressed
        let transcript = lengthPrefixed([
            context, proverIdentity, verifierIdentity,
            m.uncompressed, n.uncompressed,
            shareBytes, verifierBytes,
            z.uncompressed, v.uncompressed,
            P256Point.fixed32(w0)
        ])
        let mainKey = TapoCrypto.sha256(transcript)
        let confirmKeys = hkdf(mainKey, salt: Data(), info: "ConfirmationKeys", length: 64)
        let sharedKey = hkdf(mainKey, salt: Data(), info: "SharedKey", length: 32)
        let confirm = Data(HMAC<SHA256>.authenticationCode(for: verifierBytes, using: SymmetricKey(data: confirmKeys.prefix(32))))
        return Proof(share: shareBytes, confirm: confirm, sharedKey: sharedKey, verifierConfirmKey: confirmKeys.suffix(32))
    }

    static func hkdf(_ key: Data, salt: Data, info: String, length: Int) -> Data {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), salt: salt, info: Data(info.utf8), outputByteCount: length)
            .withUnsafeBytes { Data($0) }
    }

    private static func lengthPrefixed(_ items: [Data]) -> Data {
        var out = Data()
        for item in items {
            withUnsafeBytes(of: UInt64(item.count).littleEndian) { out.append(contentsOf: $0) }
            out.append(item)
        }
        return out
    }

    private static func pbkdf2SHA256(password: Data, salt: Data, iterations: Int, length: Int) throws -> Data {
        var output = Data(count: length)
        let status = output.withUnsafeMutableBytes { outputBytes in
            password.withUnsafeBytes { passwordBytes in
                salt.withUnsafeBytes { saltBytes in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.bindMemory(to: Int8.self).baseAddress, password.count,
                        saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                        outputBytes.bindMemory(to: UInt8.self).baseAddress, length
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw TapoCryptoError.invalidKeyMaterial }
        return output
    }
}

/// AES-128-CCM (16-byte tag, 12-byte nonce) session cipher for TPAP requests.
/// CryptoKit has no CCM mode, so CCM is built from single-block AES (RFC 3610).
struct TpapCipher: Sendable {
    private let key: Data
    private let baseNonce: Data

    init(sharedKey: Data) {
        key = TpapSpake2p.hkdf(sharedKey, salt: Data("tp-kdf-salt-aes128-key".utf8), info: "tp-kdf-info-aes128-key", length: 16)
        baseNonce = TpapSpake2p.hkdf(sharedKey, salt: Data("tp-kdf-salt-aes128-iv".utf8), info: "tp-kdf-info-aes128-iv", length: 12)
    }

    /// Sequence number (big-endian) followed by ciphertext and tag.
    func encrypt(_ plaintext: Data, sequence: Int32) throws -> Data {
        let nonce = nonce(sequence)
        let tag = try mac(plaintext, nonce: nonce)
        let ciphertext = try ctr(plaintext, nonce: nonce)
        return Self.sequenceBytes(sequence) + ciphertext + tag
    }

    func decrypt(_ body: Data, sequence: Int32) throws -> Data {
        let body = Data(body)
        guard body.count >= 4 + 16 else {
            throw TapoTransportError.invalidResponse("TPAP response of \(body.count) bytes is too short")
        }
        guard body.prefix(4) == Self.sequenceBytes(sequence) else {
            throw TapoTransportError.invalidResponse("TPAP response sequence does not match the request")
        }
        let nonce = nonce(sequence)
        let ciphertext = body.dropFirst(4).dropLast(16)
        let plaintext = try ctr(Data(ciphertext), nonce: nonce)
        let expectedTag = try mac(plaintext, nonce: nonce)
        guard Self.constantTimeEqual(expectedTag, Data(body.suffix(16))) else {
            throw TapoTransportError.invalidResponse("TPAP response failed authentication")
        }
        return plaintext
    }

    private func nonce(_ sequence: Int32) -> Data {
        baseNonce.prefix(8) + Self.sequenceBytes(sequence)
    }

    private static func sequenceBytes(_ sequence: Int32) -> Data {
        withUnsafeBytes(of: sequence.bigEndian) { Data($0) }
    }

    // CCM with L = 3 (15 - 12-byte nonce), M = 16, no associated data.
    private func mac(_ plaintext: Data, nonce: Data) throws -> Data {
        var block = Data([0x3A]) + nonce + Self.length3(plaintext.count)
        var state = try aesBlock(block)
        var offset = 0
        while offset < plaintext.count {
            block = Data(plaintext[plaintext.startIndex + offset ..< plaintext.startIndex + min(offset + 16, plaintext.count)])
            block.append(Data(count: 16 - block.count))
            state = try aesBlock(Self.xor(state, block))
            offset += 16
        }
        let s0 = try aesBlock(Data([0x02]) + nonce + Self.length3(0))
        return Self.xor(state, s0)
    }

    private func ctr(_ input: Data, nonce: Data) throws -> Data {
        var output = Data(capacity: input.count)
        var counter = 1
        var offset = 0
        while offset < input.count {
            let keystream = try aesBlock(Data([0x02]) + nonce + Self.length3(counter))
            let chunk = input[input.startIndex + offset ..< input.startIndex + min(offset + 16, input.count)]
            output.append(Self.xor(Data(chunk), keystream.prefix(chunk.count)))
            counter += 1
            offset += 16
        }
        return output
    }

    private func aesBlock(_ block: Data) throws -> Data {
        var output = Data(count: 16)
        var moved = 0
        let status = output.withUnsafeMutableBytes { outputBytes in
            block.withUnsafeBytes { blockBytes in
                key.withUnsafeBytes { keyBytes in
                    CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                            keyBytes.baseAddress, key.count, nil,
                            blockBytes.baseAddress, 16, outputBytes.baseAddress, 16, &moved)
                }
            }
        }
        guard status == CCCryptorStatus(kCCSuccess) else { throw TapoCryptoError.aesFailed(status: status) }
        return output
    }

    private static func length3(_ value: Int) -> Data {
        Data([UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
    }

    private static func xor(_ a: Data, _ b: Data) -> Data {
        Data(zip(a, b).map { $0 ^ $1 })
    }

    private static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
