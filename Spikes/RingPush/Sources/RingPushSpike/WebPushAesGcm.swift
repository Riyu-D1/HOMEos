import CryptoKit
import Foundation

/// Decrypts the legacy Web Push `aesgcm` content encoding used by Ring's
/// Android-style FCM messages. This is the draft-03 scheme used by both
/// `firebase-messaging`/`http_ece` and `@eneris/push-receiver`, not the newer
/// RFC 8188 `aes128gcm` scheme.
public enum WebPushAesGcm {
    public struct Keys: Sendable {
        public var receiverPrivateX963: Data
        public var receiverPublicX963: Data
        public var senderPublicX963: Data
        public var authSecret: Data
        public var salt: Data

        public init(
            receiverPrivateX963: Data,
            receiverPublicX963: Data,
            senderPublicX963: Data,
            authSecret: Data,
            salt: Data
        ) {
            self.receiverPrivateX963 = receiverPrivateX963
            self.receiverPublicX963 = receiverPublicX963
            self.senderPublicX963 = senderPublicX963
            self.authSecret = authSecret
            self.salt = salt
        }
    }

    /// Builds decryption keys from the two Web Push header values carried in
    /// MCS app-data. Ring/VAPID can include `p256ecdsa` and may order the
    /// parameters differently, so this intentionally parses parameters by
    /// name instead of using the positional slicing that python-ring-doorbell
    /// has to normalize for `firebase-messaging`.
    public static func keys(
        receiverPrivateX963B64URL: String,
        receiverPublicX963B64URL: String,
        authSecretB64URL: String,
        cryptoKeyHeader: String,
        encryptionHeader: String
    ) throws -> Keys {
        try Keys(
            receiverPrivateX963: Base64URL.decode(receiverPrivateX963B64URL),
            receiverPublicX963: Base64URL.decode(receiverPublicX963B64URL),
            senderPublicX963: requiredParameterData(named: "dh", in: cryptoKeyHeader),
            authSecret: Base64URL.decode(authSecretB64URL),
            salt: requiredParameterData(named: "salt", in: encryptionHeader)
        )
    }

    public static func headerParameter(named name: String, in header: String) -> String? {
        for segment in header.split(separator: ";", omittingEmptySubsequences: false) {
            let pair = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let equalsIndex = pair.firstIndex(of: "=") else {
                continue
            }
            let parameterName = pair[..<equalsIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            guard parameterName == name else {
                continue
            }
            return String(pair[pair.index(after: equalsIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private static func requiredParameterData(named name: String, in header: String) throws -> Data {
        guard let value = headerParameter(named: name, in: header), !value.isEmpty else {
            throw RingPushSpikeError.missingWebPushHeaderParameter
        }
        return try Base64URL.decode(value)
    }

    public static func decrypt(
        _ ciphertext: Data,
        keys: Keys,
        recordSize: Int = 4096
    ) throws -> Data {
        guard keys.salt.count == 16,
              keys.receiverPublicX963.count == 65,
              keys.senderPublicX963.count == 65,
              !keys.authSecret.isEmpty else {
            throw RingPushSpikeError.invalidWebPushKeyMaterial
        }

        let receiverPrivate = try P256.KeyAgreement.PrivateKey(x963Representation: keys.receiverPrivateX963)
        let senderPublic = try P256.KeyAgreement.PublicKey(x963Representation: keys.senderPublicX963)
        let ecdhSecret = try receiverPrivate.sharedSecretFromKeyAgreement(with: senderPublic)
        let ecdhSecretData = ecdhSecret.withUnsafeBytes { Data($0) }

        // draft-ietf-webpush-encryption-03:
        // 1. HKDF-Extract/Expand ECDH with the auth secret and
        //    "Content-Encoding: auth\0".
        // 2. Use the result as input key material for separate key/nonce HKDFs
        //    whose info strings include the P-256 sender/receiver key context.
        let authInputKey = SymmetricKey(data: ecdhSecretData)
        let authKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: authInputKey,
            salt: keys.authSecret,
            info: Data("Content-Encoding: auth\0".utf8),
            outputByteCount: 32
        )

        var context = Data("P-256\0".utf8)
        appendUInt16(keys.receiverPublicX963.count, to: &context)
        context.append(keys.receiverPublicX963)
        appendUInt16(keys.senderPublicX963.count, to: &context)
        context.append(keys.senderPublicX963)

        let keyInfo = Data("Content-Encoding: aesgcm\0".utf8) + context
        let nonceInfo = Data("Content-Encoding: nonce\0".utf8) + context
        let recordKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: authKey,
            salt: keys.salt,
            info: keyInfo,
            outputByteCount: 16
        )
        let nonceKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: authKey,
            salt: keys.salt,
            info: nonceInfo,
            outputByteCount: 12
        )
        let baseNonce = nonceKey.withUnsafeBytes { Data($0) }

        var plaintext = Data()
        var offset = 0
        var counter: UInt64 = 0
        let encryptedRecordStride = recordSize + 16
        // In the legacy scheme the final encrypted record must be shorter than
        // a full stride. `http_ece` treats an exact multiple as evidence that
        // the required final/padding-only record is missing.
        guard ciphertext.count % encryptedRecordStride != 0 else {
            throw RingPushSpikeError.truncatedWebPushMessage
        }
        while offset < ciphertext.count {
            let end = min(offset + encryptedRecordStride, ciphertext.count)
            let record = ciphertext[offset..<end]
            guard record.count > 16 else {
                throw RingPushSpikeError.invalidWebPushPadding
            }
            let body = Data(record.prefix(record.count - 16))
            let tag = Data(record.suffix(16))
            let nonce = try AES.GCM.Nonce(data: nonceForRecord(baseNonce: baseNonce, counter: counter))
            let sealedBox = try AES.GCM.SealedBox(
                nonce: nonce,
                ciphertext: body,
                tag: tag
            )
            let opened = try AES.GCM.open(sealedBox, using: recordKey)
            plaintext.append(try removeLegacyPadding(opened))
            offset = end
            counter += 1
        }
        return plaintext
    }

    private static func appendUInt16(_ value: Int, to data: inout Data) {
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8(value & 0xff))
    }

    private static func nonceForRecord(baseNonce: Data, counter: UInt64) -> Data {
        precondition(baseNonce.count == 12)
        var mask: UInt64 = 0
        for byte in baseNonce.suffix(8) {
            mask = (mask << 8) | UInt64(byte)
        }
        let value = mask ^ counter
        var result = Data(baseNonce.prefix(4))
        for shift in stride(from: 56, through: 0, by: -8) {
            result.append(UInt8((value >> UInt64(shift)) & 0xff))
        }
        return result
    }

    private static func removeLegacyPadding(_ plaintext: Data) throws -> Data {
        guard plaintext.count >= 2 else {
            throw RingPushSpikeError.invalidWebPushPadding
        }
        let paddingLength = (Int(plaintext[plaintext.startIndex]) << 8)
            | Int(plaintext[plaintext.index(after: plaintext.startIndex)])
        let payloadIndex = plaintext.index(plaintext.startIndex, offsetBy: 2 + paddingLength)
        guard payloadIndex <= plaintext.endIndex else {
            throw RingPushSpikeError.invalidWebPushPadding
        }
        let paddingStart = plaintext.index(plaintext.startIndex, offsetBy: 2)
        guard plaintext[paddingStart..<payloadIndex].allSatisfy({ $0 == 0 }) else {
            throw RingPushSpikeError.invalidWebPushPadding
        }
        return Data(plaintext[payloadIndex...])
    }
}
