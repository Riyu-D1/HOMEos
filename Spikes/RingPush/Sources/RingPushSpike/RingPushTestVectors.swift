import Foundation

/// Cross-language test vector generated with test-only, throwaway P-256 keys
/// and independently decrypted byte-for-byte with Python `http_ece` 1.2.2.
/// It proves byte compatibility with the legacy aesgcm scheme; none of this
/// material is a real credential.
public enum RingPushTestVectors {
    public static let receiverPublicB64URL = "BM-5XR6DerMfYOBNwB4A3McG4DbAklJ2cn7MgIIbyuGIAOpjqF5u9cbAgbxE_wL4FtxbVQLXRSDRuNJQcFSabzg"
    public static let receiverPrivateX963B64URL = "BM-5XR6DerMfYOBNwB4A3McG4DbAklJ2cn7MgIIbyuGIAOpjqF5u9cbAgbxE_wL4FtxbVQLXRSDRuNJQcFSabzhB9hahcXYa9n82NjTOTZrw28oI5hr1nAFzOslRQOuPeA"
    public static let senderPublicB64URL = "BAK6x3sTxGcjIhQupABI6fEHu-daR2mo6Ktzc3Hi8Xj9yuWbTHiM8zgCwuEM6oh34Qvq9V-EBBo3ixrvs2eYf54"
    public static let authSecretB64URL = "ABEiM0RVZneImaq7zN3u_w"
    public static let saltB64URL = "ECEyQ1RldoeYqbq73L3tDw"
    public static let ciphertextB64URL = "Q9uXKhC43hICx_zxv5DbL6Sl238YZuZ_1Xm_WfpVfQqJCDph-VqbVhkrran_UvhOekKjaS7rhXTjckD7Jx64vvjtNuzpYqhoP4OzRH50M0Fvb7x4T7XKL7nxVxOZYcsb04QIOfGTsJ0OjbaS3KVUWPHBOnHpNB6kpNy42Yku6_O_zicqN69yH7YI6I3Wr0w9n0_Nvr6MUxApvHjvPt_rFaA9no4TNWAQUJFRN5n2xbCAtQquXUedR-dxdWan8zxRlGuTLbz0Gjm8V6j1vkWU1Ozy-jXvaIEX7HIyBPDEZGpePYHRscrGK13f2I79vCbLw1yk-b55MYE5W3l09AldMCxqehgrHdLFAiHri9l0JMRLbS8hB89-Isi9rOoztV8YLItXXAXwdiNwn5XZZFikxoqggSW-PomVATvMSUcKih5X0lw3Q2Y0i8BtOv44BSksVyCg6w"
    public static let plaintextB64URL = "eyJkYXRhIjp7ImRldmljZSI6eyJpZCI6MTIzNDU2Nzg5LCJraW5kIjoiZmxvb2RsaWdodF92MiIsIm5hbWUiOiJHYXJkZW4gRmxvb2RjYW0ifSwiZXZlbnQiOnsiZGluZyI6eyJpZCI6IjEyMzQ1Njc4OTAxMjM0NTY3ODkiLCJjcmVhdGVkX2F0IjoiMjAyNC0wOC0yOVQxNTozMzo0MVoiLCJzdWJ0eXBlIjoibW90aW9uIiwiZGV0ZWN0aW9uX3R5cGUiOiJtb3Rpb24ifX19LCJhbmRyb2lkX2NvbmZpZyI6eyJjYXRlZ29yeSI6ImNvbS5yaW5nLnBuLmxpdmUtZXZlbnQubW90aW9uIiwiYm9keSI6IlRoZXJlIGlzIG1vdGlvbiBhdCB5b3VyIEdhcmRlbiBGbG9vZGNhbSJ9fQ"

    public static func webPushKeys() throws -> WebPushAesGcm.Keys {
        try WebPushAesGcm.Keys(
            receiverPrivateX963: Base64URL.decode(receiverPrivateX963B64URL),
            receiverPublicX963: Base64URL.decode(receiverPublicB64URL),
            senderPublicX963: Base64URL.decode(senderPublicB64URL),
            authSecret: Base64URL.decode(authSecretB64URL),
            salt: Base64URL.decode(saltB64URL)
        )
    }

    public static func decryptReferenceCiphertext() throws -> Data {
        try WebPushAesGcm.decrypt(
            Base64URL.decode(ciphertextB64URL),
            keys: webPushKeys()
        )
    }

    public static func referencePlaintext() throws -> Data {
        try Base64URL.decode(plaintextB64URL)
    }
}
