import Foundation
#if canImport(Security)
import Security

final class TapoRSAKeyPair: @unchecked Sendable {
    let privateKey: SecKey
    let publicKey: SecKey

    init(privateKey: SecKey, publicKey: SecKey) {
        self.privateKey = privateKey
        self.publicKey = publicKey
    }

    static func generate(bits: Int) throws -> TapoRSAKeyPair {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: bits,
            kSecAttrIsPermanent as String: false
        ]
        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw TapoCryptoError.rsaFailure(error?.takeRetainedValue().localizedDescription ?? "Unable to generate RSA key")
        }
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw TapoCryptoError.rsaFailure("Unable to derive RSA public key")
        }
        return TapoRSAKeyPair(privateKey: privateKey, publicKey: publicKey)
    }

    func publicKeyPKCS1DER() throws -> Data {
        var error: Unmanaged<CFError>?
        guard let data = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            throw TapoCryptoError.rsaFailure(error?.takeRetainedValue().localizedDescription ?? "Unable to export RSA public key")
        }
        return data
    }

    func publicKeySPKIDER() throws -> Data {
        let pkcs1 = try publicKeyPKCS1DER()
        let algorithmIdentifier: [UInt8] = [
            0x30, 0x0d,
            0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01,
            0x05, 0x00
        ]
        let bitString = derTLV(0x03, [0x00] + [UInt8](pkcs1))
        return Data(derTLV(0x30, algorithmIdentifier + bitString))
    }

    func publicKeyPEM() throws -> String {
        let base64 = try publicKeySPKIDER().base64EncodedString()
        return "-----BEGIN PUBLIC KEY-----\n\(base64)\n-----END PUBLIC KEY-----\n"
    }

    func publicKeyWrappedPEM() throws -> String {
        let base64 = try publicKeySPKIDER().base64EncodedString()
        let lines = stride(from: 0, to: base64.count, by: 64).map { offset -> String in
            let start = base64.index(base64.startIndex, offsetBy: offset)
            let end = base64.index(start, offsetBy: min(64, base64.count - offset))
            return String(base64[start..<end])
        }
        return "-----BEGIN PUBLIC KEY-----\n\(lines.joined(separator: "\n"))\n-----END PUBLIC KEY-----\n"
    }

    func decryptPKCS1(_ ciphertext: Data) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let plaintext = SecKeyCreateDecryptedData(privateKey, .rsaEncryptionPKCS1, ciphertext as CFData, &error) as Data? else {
            throw TapoCryptoError.rsaFailure(error?.takeRetainedValue().localizedDescription ?? "RSA PKCS#1 decrypt failed")
        }
        return plaintext
    }

    func decryptOAEPSHA1(_ ciphertext: Data) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let plaintext = SecKeyCreateDecryptedData(privateKey, .rsaEncryptionOAEPSHA1, ciphertext as CFData, &error) as Data? else {
            throw TapoCryptoError.rsaFailure(error?.takeRetainedValue().localizedDescription ?? "RSA OAEP SHA1 decrypt failed")
        }
        return plaintext
    }

    private func derTLV(_ tag: UInt8, _ value: [UInt8]) -> [UInt8] {
        let length = value.count
        let encodedLength: [UInt8]
        if length < 0x80 {
            encodedLength = [UInt8(length)]
        } else if length < 0x100 {
            encodedLength = [0x81, UInt8(length)]
        } else {
            encodedLength = [0x82, UInt8(length >> 8), UInt8(length & 0xff)]
        }
        return [tag] + encodedLength + value
    }
}
#endif
