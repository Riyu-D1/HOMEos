import Foundation
import CryptoKit
import CommonCrypto

enum TapoCryptoError: Error, Equatable, Sendable {
    case aesFailed(status: CCCryptorStatus)
    case invalidKeyMaterial
    case invalidUTF8
    case rsaFailure(String)
}

enum TapoCrypto {
    static func md5(_ data: Data) -> Data {
        Data(Insecure.MD5.hash(data: data))
    }

    static func sha1(_ data: Data) -> Data {
        Data(Insecure.SHA1.hash(data: data))
    }

    static func sha256(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    static func randomBytes(_ count: Int) -> Data {
        var data = Data(count: count)
        data.withUnsafeMutableBytes { bytes in
            if let baseAddress = bytes.baseAddress {
                arc4random_buf(baseAddress, count)
            }
        }
        return data
    }

    static func aesCBCEncrypt(_ plaintext: Data, key: Data, iv: Data) throws -> Data {
        try aesCrypt(operation: CCOperation(kCCEncrypt), input: plaintext, key: key, iv: iv)
    }

    static func aesCBCDecrypt(_ ciphertext: Data, key: Data, iv: Data) throws -> Data {
        try aesCrypt(operation: CCOperation(kCCDecrypt), input: ciphertext, key: key, iv: iv)
    }

    private static func aesCrypt(operation: CCOperation, input: Data, key: Data, iv: Data) throws -> Data {
        guard key.count == kCCKeySizeAES128 || key.count == kCCKeySizeAES192 || key.count == kCCKeySizeAES256,
              iv.count == kCCBlockSizeAES128 else {
            throw TapoCryptoError.invalidKeyMaterial
        }

        var output = Data(count: input.count + kCCBlockSizeAES128)
        let outputCapacity = output.count
        var outputLength = 0
        let status = output.withUnsafeMutableBytes { outputBytes -> CCCryptorStatus in
            input.withUnsafeBytes { inputBytes in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            operation,
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress,
                            key.count,
                            ivBytes.baseAddress,
                            inputBytes.baseAddress,
                            input.count,
                            outputBytes.baseAddress,
                            outputCapacity,
                            &outputLength
                        )
                    }
                }
            }
        }
        guard status == CCCryptorStatus(kCCSuccess) else {
            throw TapoCryptoError.aesFailed(status: status)
        }
        output.count = outputLength
        return output
    }
}

extension Data {
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }

    static func +(lhs: Data, rhs: Data) -> Data {
        var result = lhs
        result.append(rhs)
        return result
    }
}
