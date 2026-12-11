import Foundation
import Testing
#if canImport(Security)
import Security
#endif
@testable import HomeCore

struct TapoCryptoTests {
    private let localSeed = Data(hexString: "000102030405060708090a0b0c0d0e0f")!
    private let remoteSeed = Data(hexString: "101112131415161718191a1b1c1d1e1f")!
    private let credentials = TapoCredentials(username: "user@example.com", password: "password123")

    @Test func klapV1VectorsMatchReferenceBehaviour() throws {
        let authHash = KlapAuthentication.authHash(credentials: credentials, version: .v1)
        #expect(authHash.hexString == "5f03c81deeba76ab46ecedc0d3350b91")
        #expect(KlapAuthentication.handshake1Hash(localSeed: localSeed, remoteSeed: remoteSeed, authHash: authHash, version: .v1).hexString == "a0093a95c096357f0062226a7eb15d7984face8adc0711caf8ec58cc44881467")
        #expect(KlapAuthentication.handshake2Hash(localSeed: localSeed, remoteSeed: remoteSeed, authHash: authHash, version: .v1).hexString == "80636bbbe7137852b8eb869f9790cf0a2dc6c4652908b9c8ab15a78eefe0b0d8")

        var session = KlapEncryptionSession(localSeed: localSeed, remoteSeed: remoteSeed, authHash: authHash)
        let encrypted = try session.encrypt(Data(#"{"method":"get_device_info"}"#.utf8))
        #expect(encrypted.sequence == 474403071)
        #expect(encrypted.payload.hexString == "6466e6b073e94b51a3033595fd8a0b24a4140fb49374c5b5c0775d0b3c2be29f9ae33e43b2e965255fe189c46523271bee959652e3b3d90521ddd8073c3ffff2")
        let decrypted = try session.decrypt(encrypted.payload, sequence: encrypted.sequence)
        #expect(String(data: decrypted, encoding: .utf8) == #"{"method":"get_device_info"}"#)
    }

    @Test func klapV2VectorsMatchReferenceBehaviour() throws {
        let authHash = KlapAuthentication.authHash(credentials: credentials, version: .v2)
        #expect(authHash.hexString == "35365bf4467b1b0fa6569d60a5fa0b11ebc3010dc9b6c9018da3c00d9969e404")
        #expect(KlapAuthentication.handshake1Hash(localSeed: localSeed, remoteSeed: remoteSeed, authHash: authHash, version: .v2).hexString == "21f27ccace7cf984d6ed402aa09db27fb98f16573f83e0e71b37e84b8f35d3d5")
        #expect(KlapAuthentication.handshake2Hash(localSeed: localSeed, remoteSeed: remoteSeed, authHash: authHash, version: .v2).hexString == "5f307e5b07fa7157e8bf0d9ec5cb2e9fa08c8aca433df2d199b5962ed9859ce6")

        var session = KlapEncryptionSession(localSeed: localSeed, remoteSeed: remoteSeed, authHash: authHash)
        let encrypted = try session.encrypt(Data(#"{"method":"get_device_info"}"#.utf8))
        #expect(encrypted.sequence == 1807901054)
        #expect(encrypted.payload.hexString == "f74c5237c1a4dd2ee9ee961d4c111daa0d3ee9186103b30fd8b0d9daf1fdef59b0e83b99254f670740306a8f0fe272da15b70c8bea55119c982ba0fc446c8f6e")
    }

    @Test func invalidKlapSignatureIsRejected() throws {
        let authHash = KlapAuthentication.authHash(credentials: credentials, version: .v1)
        var session = KlapEncryptionSession(localSeed: localSeed, remoteSeed: remoteSeed, authHash: authHash)
        var encrypted = try session.encrypt(Data("test".utf8)).payload
        encrypted[0] ^= 0xff
        #expect(throws: HomeCoreError.self) {
            try session.decrypt(encrypted, sequence: 1)
        }
    }


    @Test func xorEncryptionMatchesReferenceAlgorithm() throws {
        let plaintext = Data(#"{"system":{"get_sysinfo":{}}}"#.utf8)
        let encrypted = TapoXorEncryption.encrypt(plaintext, includeLengthPrefix: false)
        #expect(TapoXorEncryption.decrypt(encrypted) == plaintext)
        var lengthPrefixed = TapoXorEncryption.encrypt(plaintext)
        #expect(lengthPrefixed.count == plaintext.count + 4)
        lengthPrefixed.removeFirst(4)
        #expect(lengthPrefixed == encrypted)
    }

    @Test func crc32UsesStandardIEEEChecksum() {
        #expect(CRC32.checksum(Data("123456789".utf8)) == 0xcbf43926)
    }


    @Test func discoveryQueryMatchesReferenceFraming() throws {
        let base64 = String(repeating: "A", count: 216)
        let lines = stride(from: 0, to: base64.count, by: 64).map { offset -> String in
            let start = base64.index(base64.startIndex, offsetBy: offset)
            let end = base64.index(start, offsetBy: min(64, base64.count - offset))
            return String(base64[start..<end])
        }
        let pem = "-----BEGIN PUBLIC KEY-----\n" + lines.joined(separator: "\n") + "\n-----END PUBLIC KEY-----\n"
        let query = try TapoDiscoveryQuery.aesQuery(publicKeyPEM: pem, secret: 0x01020304)
        #expect(query.count == 319)
        #expect(query[0] == 2)
        #expect(query[1] == 0)
        #expect(query[2] == 0)
        #expect(query[3] == 1)
        #expect(query[4] == 1)
        #expect(query[5] == 47)
        #expect(query[6] == 17)
        #expect(query[8] == 1)
        #expect(query[9] == 2)
        #expect(query[10] == 3)
        #expect(query[11] == 4)
        #expect(query[12...15].hexString == "41a2aafd")
    }

    @Test func rsaPublicKeyIsSPKIAndDecryptRoundTrips() throws {
        #if canImport(Security)
        let pair = try TapoRSAKeyPair.generate(bits: 1024)
        let pem = try pair.publicKeyPEM()
        #expect(pem.hasPrefix("-----BEGIN PUBLIC KEY-----\n"))
        #expect(pem.contains("\n-----END PUBLIC KEY-----\n"))
        let secret = Data(repeating: 0x42, count: 32)
        var error: Unmanaged<CFError>?
        let encrypted = SecKeyCreateEncryptedData(pair.publicKey, .rsaEncryptionPKCS1, secret as CFData, &error) as Data?
        #expect(error == nil)
        #expect(encrypted != nil)
        if let encrypted {
            #expect(try pair.decryptPKCS1(encrypted) == secret)
        }
        var oaepError: Unmanaged<CFError>?
        let oaepEncrypted = SecKeyCreateEncryptedData(pair.publicKey, .rsaEncryptionOAEPSHA1, secret as CFData, &oaepError) as Data?
        #expect(oaepError == nil)
        if let oaepEncrypted {
            #expect(try pair.decryptOAEPSHA1(oaepEncrypted) == secret)
        }
        #endif
    }
}

extension Data {
    init?(hexString: String) {
        guard hexString.count % 2 == 0 else { return nil }
        var data = Data()
        data.reserveCapacity(hexString.count / 2)
        var index = hexString.startIndex
        while index < hexString.endIndex {
            let next = hexString.index(index, offsetBy: 2)
            guard let byte = UInt8(hexString[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        self = data
    }
}
