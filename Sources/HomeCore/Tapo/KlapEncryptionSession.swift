import Foundation

enum KlapVersion: Int, Sendable, Codable {
    case v1 = 1
    case v2 = 2
}

public struct TapoCredentials: Hashable, Codable, Sendable {
    public var username: String
    public var password: String

    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }

    static let blank = TapoCredentials(username: "", password: "")
    static let kasa = TapoCredentials(username: "kasa@tp-link.net", password: "kasaSetup")
    static let tapo = TapoCredentials(username: "test@tp-link.net", password: "test")
    static let tapoCamera = TapoCredentials(username: "admin", password: "admin")
    static let tapoCameraLV3 = TapoCredentials(username: "admin", password: "TPL075526460603")
    static let kasaCamera = TapoCredentials(username: "admin", password: "21232f297a57a5a743894a0e4a801fc3")
}

enum KlapAuthentication {
    static func authHash(credentials: TapoCredentials, version: KlapVersion) -> Data {
        switch version {
        case .v1:
            let usernameHash = TapoCrypto.md5(Data(credentials.username.utf8))
            let passwordHash = TapoCrypto.md5(Data(credentials.password.utf8))
            return TapoCrypto.md5(usernameHash + passwordHash)
        case .v2:
            let usernameHash = TapoCrypto.sha1(Data(credentials.username.utf8))
            let passwordHash = TapoCrypto.sha1(Data(credentials.password.utf8))
            return TapoCrypto.sha256(usernameHash + passwordHash)
        }
    }

    static func handshake1Hash(localSeed: Data, remoteSeed: Data, authHash: Data, version: KlapVersion) -> Data {
        switch version {
        case .v1:
            return TapoCrypto.sha256(localSeed + authHash)
        case .v2:
            return TapoCrypto.sha256(localSeed + remoteSeed + authHash)
        }
    }

    static func handshake2Hash(localSeed: Data, remoteSeed: Data, authHash: Data, version: KlapVersion) -> Data {
        switch version {
        case .v1:
            return TapoCrypto.sha256(remoteSeed + authHash)
        case .v2:
            return TapoCrypto.sha256(remoteSeed + localSeed + authHash)
        }
    }
}

struct KlapEncryptionSession: Sendable {
    private let key: Data
    private let ivPrefix: Data
    private let signaturePrefix: Data
    private var sequence: Int32

    init(localSeed: Data, remoteSeed: Data, authHash: Data) {
        key = TapoCrypto.sha256(Data("lsk".utf8) + localSeed + remoteSeed + authHash).prefix(16)
        let ivMaterial = TapoCrypto.sha256(Data("iv".utf8) + localSeed + remoteSeed + authHash)
        ivPrefix = ivMaterial.prefix(12)
        let sequenceBytes = ivMaterial.suffix(4)
        sequence = sequenceBytes.withUnsafeBytes { rawBuffer in
            Int32(bigEndian: rawBuffer.load(as: Int32.self))
        }
        signaturePrefix = TapoCrypto.sha256(Data("ldk".utf8) + localSeed + remoteSeed + authHash).prefix(28)
    }

    var currentSequence: Int32 {
        sequence
    }

    mutating func encrypt(_ plaintext: Data) throws -> (payload: Data, sequence: Int32) {
        sequence = sequence &+ 1
        let sequenceData = Self.packSequence(sequence)
        let iv = ivPrefix + sequenceData
        let ciphertext = try TapoCrypto.aesCBCEncrypt(plaintext, key: key, iv: iv)
        let signature = TapoCrypto.sha256(signaturePrefix + sequenceData + ciphertext)
        return (signature + ciphertext, sequence)
    }

    func isSigned(_ message: Data, sequence: Int32) -> Bool {
        guard message.count >= 48 else { return false }
        let sequenceData = Self.packSequence(sequence)
        let ciphertext = message.dropFirst(32)
        let expected = TapoCrypto.sha256(signaturePrefix + sequenceData + ciphertext)
        return message.prefix(32).elementsEqual(expected)
    }

    func decrypt(_ message: Data, sequence: Int32) throws -> Data {
        guard message.count >= 48, (message.count - 32) % 16 == 0 else {
            throw HomeCoreError.invalidResponse("KLAP response has invalid length \(message.count)")
        }
        guard isSigned(message, sequence: sequence) else {
            throw HomeCoreError.invalidResponse("KLAP response signature is invalid")
        }
        let sequenceData = Self.packSequence(sequence)
        let iv = ivPrefix + sequenceData
        return try TapoCrypto.aesCBCDecrypt(message.dropFirst(32), key: key, iv: iv)
    }

    static func packSequence(_ sequence: Int32) -> Data {
        var bigEndian = sequence.bigEndian
        return Data(bytes: &bigEndian, count: MemoryLayout<Int32>.size)
    }
}
