import Foundation

/// Cross-language test vectors generated with test-only, throwaway P-256 keys
/// and independently decrypted byte-for-byte with Python `http_ece` 1.2.2.
/// They prove byte compatibility with the legacy aesgcm scheme; none of this
/// material is a real credential.
public enum RingPushTestVectors {
    public static let receiverPublicB64URL = "BM-5XR6DerMfYOBNwB4A3McG4DbAklJ2cn7MgIIbyuGIAOpjqF5u9cbAgbxE_wL4FtxbVQLXRSDRuNJQcFSabzg"
    public static let receiverPrivateX963B64URL = "BM-5XR6DerMfYOBNwB4A3McG4DbAklJ2cn7MgIIbyuGIAOpjqF5u9cbAgbxE_wL4FtxbVQLXRSDRuNJQcFSabzhB9hahcXYa9n82NjTOTZrw28oI5hr1nAFzOslRQOuPeA"
    public static let senderPublicB64URL = "BAK6x3sTxGcjIhQupABI6fEHu-daR2mo6Ktzc3Hi8Xj9yuWbTHiM8zgCwuEM6oh34Qvq9V-EBBo3ixrvs2eYf54"
    public static let authSecretB64URL = "ABEiM0RVZneImaq7zN3u_w"
    public static let saltB64URL = "ECEyQ1RldoeYqbq73L3tDw"
    public static let ciphertextB64URL = "Q9uXKhC43hICx_zxv5DbL6Sl238YZuZ_1Xm_WfpVfQqJCDph-VqbVhkrran_UvhOekKjaS7rhXTjckD7Jx64vvjtNuzpYqhoP4OzRH50M0Fvb7x4T7XKL7nxVxOZYcsb04QIOfGTsJ0OjbaS3KVUWPHBOnHpNB6kpNy42Yku6_O_zicqN69yH7YI6I3Wr0w9n0_Nvr6MUxApvHjvPt_rFaA9no4TNWAQUJFRN5n2xbCAtQquXUedR-dxdWan8zxRlGuTLbz0Gjm8V6j1vkWU1Ozy-jXvaIEX7HIyBPDEZGpePYHRscrGK13f2I79vCbLw1yk-b55MYE5W3l09AldMCxqehgrHdLFAiHri9l0JMRLbS8hB89-Isi9rOoztV8YLItXXAXwdiNwn5XZZFikxoqggSW-PomVATvMSUcKih5X0lw3Q2Y0i8BtOv44BSksVyCg6w"
    public static let plaintextB64URL = "eyJkYXRhIjp7ImRldmljZSI6eyJpZCI6MTIzNDU2Nzg5LCJraW5kIjoiZmxvb2RsaWdodF92MiIsIm5hbWUiOiJHYXJkZW4gRmxvb2RjYW0ifSwiZXZlbnQiOnsiZGluZyI6eyJpZCI6IjEyMzQ1Njc4OTAxMjM0NTY3ODkiLCJjcmVhdGVkX2F0IjoiMjAyNC0wOC0yOVQxNTozMzo0MVoiLCJzdWJ0eXBlIjoibW90aW9uIiwiZGV0ZWN0aW9uX3R5cGUiOiJtb3Rpb24ifX19LCJhbmRyb2lkX2NvbmZpZyI6eyJjYXRlZ29yeSI6ImNvbS5yaW5nLnBuLmxpdmUtZXZlbnQubW90aW9uIiwiYm9keSI6IlRoZXJlIGlzIG1vdGlvbiBhdCB5b3VyIEdhcmRlbiBGbG9vZGNhbSJ9fQ"

    /// A compact plaintext intentionally spanning eight aesgcm records at a
    /// 64-byte record size. The encrypted stride is 80 bytes (record size plus
    /// the 16-byte GCM tag), with a 74-byte final record.
    public static let multiRecordSize = 64
    public static let multiReceiverPublicB64URL = "BKxAXVneNXKc41MrKfU3oi9rQxwK9w6208kAQOKSizy2QB-u2Rk755BmfoX2vyR3efaqcsUqlbleqNEcaSc4GNk"
    public static let multiReceiverPrivateX963B64URL = "BKxAXVneNXKc41MrKfU3oi9rQxwK9w6208kAQOKSizy2QB-u2Rk755BmfoX2vyR3efaqcsUqlbleqNEcaSc4GNlMKvNEFiqsC3ZmCekJH_2A0C6zeQJvQdEH3OALVbGyoA"
    public static let multiSenderPublicB64URL = "BKBj_qSxgMFihnyUPJORpIVjFm2_4E8Cj-m1S85-MIwlOdYDNiJnAONbE5AwlLECjypmPBWmemxLrtwC4S96H8I"
    public static let multiAuthSecretB64URL = "Y29tcGFjdC1tdWx0aS0xNg"
    public static let multiSaltB64URL = "Y29tcGFjdC1zYWx0LTE2IQ"
    public static let multiCiphertextB64URL = "9b31XJpnxVt3jfuu3BBypdR48dV_nkpI0T9qKwDkOf7RY4VxM-o_5dMLNIJY95eNVOqxel0ZNdIF11BK_ri9tMb8IuWyxXrJgQUhXMFpn-C_GcKVuu8w7ygqKrn4Oo5obFTgaunCGPIHEs48wD5lrD9UDMPfO1LYKxcMI9YYDaYpMx89qiVoVf3cpQYpmpW3Y0vquHDNNHNud2bC2VxCLZaOszzgIs2PiSQwPiQJ0Ql_2p7G0OPwGkcZVKStspdvIbNFv79Sq7Ds-hEfGXJ6hnDcfoZ0itzRvz5gouzisv4KzCjj87iGKg75HhWk4vBJb6TMmx92fAUHEAN822Qv3xQoTw8SctW5oc-qxZpem7upEY05HmB4rZ7mjBs7JnvxdkTnACKTGCB47FyBMSbCuiSnLQSA4N-ok_BMtdhssmiYG21D13yk7cr6OElfZsQtHW99GL9OHioVdasEJU-xOBQsmwrwxoEijjyFabwcaXJ0Nz4nWZx2pbFWgfYbmiJzMM41bgxRg-riHu2Rs0haU0OirZALhhNvSu3_3EHXhED0aHrV855CZ67VaJ07PizxVshpwVV4u2satlEThEpY9BpumdEOreAn-Lvn5PbukHZ7hwfkFpDUmqDh9VK4wies6h1LvZg0i2XZB3dQJIf8IYOrRKknRZB_1W1nxT7qZBvVfXBzmys2sX14m7asEwRIUlDcrekRp1Qzh51_9mkZy9yfvkx1HEmGq6CEGufAozv_VaAqkSpPCm5sIUqjZdDsvAyEo7uLGMevHbda4V8g3TEpaxFfcQl3davy_hRAwdNghIyCV0PF7aGd3KXXYkvo_bGQr224RZgZAw"
    public static let multiPlaintextB64URL = "eyJkYXRhIjp7ImRldmljZSI6eyJpZCI6MTIzNDU2Nzg5LCJraW5kIjoiZmxvb2RsaWdodF92MiIsIm5hbWUiOiJHYXJkZW4gRmxvb2RjYW0ifSwiZXZlbnQiOnsiZGluZyI6eyJpZCI6Im11bHRpLXJlY29yZC1zeW50aGV0aWMiLCJjcmVhdGVkX2F0IjoiMjAyNC0wOC0yOVQxNTozMzo0MVoiLCJzdWJ0eXBlIjoibW90aW9uIiwiZGV0ZWN0aW9uX3R5cGUiOiJtb3Rpb24ifX19LCJhbmRyb2lkX2NvbmZpZyI6eyJjYXRlZ29yeSI6ImNvbS5yaW5nLnBuLmxpdmUtZXZlbnQubW90aW9uIiwiYm9keSI6IlN5bnRoZXRpYyBtdWx0aS1yZWNvcmQgdGVzdCB2ZWN0b3IifSwiZmlsbCI6Inh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHh4eHgifQ"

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

    public static func multiRecordWebPushKeys() throws -> WebPushAesGcm.Keys {
        try WebPushAesGcm.Keys(
            receiverPrivateX963: Base64URL.decode(multiReceiverPrivateX963B64URL),
            receiverPublicX963: Base64URL.decode(multiReceiverPublicB64URL),
            senderPublicX963: Base64URL.decode(multiSenderPublicB64URL),
            authSecret: Base64URL.decode(multiAuthSecretB64URL),
            salt: Base64URL.decode(multiSaltB64URL)
        )
    }

    public static func decryptMultiRecordCiphertext() throws -> Data {
        try WebPushAesGcm.decrypt(
            Base64URL.decode(multiCiphertextB64URL),
            keys: multiRecordWebPushKeys(),
            recordSize: multiRecordSize
        )
    }

    public static func multiRecordPlaintext() throws -> Data {
        try Base64URL.decode(multiPlaintextB64URL)
    }
}
