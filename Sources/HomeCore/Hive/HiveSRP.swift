import Foundation
import CryptoKit
import BigInt

enum HiveSRPError: Error, Equatable, Sendable {
    case invalidHex
    case zeroU
    case invalidA
}

struct HiveSRP {
    static let nHex =
        "FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD1" +
        "29024E088A67CC74020BBEA63B139B22514A08798E3404DD" +
        "EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245" +
        "E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED" +
        "EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3D" +
        "C2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F" +
        "83655D23DCA3AD961C62F356208552BB9ED529077096966D" +
        "670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B" +
        "E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9" +
        "DE2BCBF6955817183995497CEA956AE515D2261898FA0510" +
        "15728E5A8AAAC42DAD33170D04507A33A85521ABDF1CBA64" +
        "ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7" +
        "ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6B" +
        "F12FFA06D98A0864D87602733EC86A64521F2B18177B200C" +
        "BBE117577A615D6C770988C0BAD946E208E24FA074E5AB31" +
        "43DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF"

    static let n = BigUInt(nHex, radix: 16)!
    static let g = BigUInt(2)
    static let k = BigUInt(hexHash(paddedHex(n) + paddedHex(g)), radix: 16)!
    static let hkdfInfo = Data("Caldera Derived Key".utf8)

    let smallA: BigUInt
    let largeA: BigUInt

    init(smallA: BigUInt? = nil) throws {
        if let smallA {
            self.smallA = smallA
        } else {
            self.smallA = BigUInt(Self.randomBytes(128)) % Self.n
        }
        largeA = Self.g.power(self.smallA, modulus: Self.n)
        guard !largeA.isZero else { throw HiveSRPError.invalidA }
    }

    var largeAHex: String {
        String(largeA, radix: 16)
    }

    func passwordAuthenticationKey(poolID: String, userID: String, password: String, serverBHex: String, saltHex: String) throws -> Data {
        let poolSuffix = poolID.split(separator: "_", maxSplits: 1).last.map(String.init) ?? poolID
        let usernamePassword = "\(poolSuffix)\(userID):\(password)"
        return try authenticationKey(secretMaterial: usernamePassword, serverBHex: serverBHex, saltHex: saltHex)
    }

    func deviceAuthenticationKey(deviceGroupKey: String, deviceKey: String, devicePassword: String, serverBHex: String, saltHex: String) throws -> Data {
        try authenticationKey(secretMaterial: "\(deviceGroupKey)\(deviceKey):\(devicePassword)", serverBHex: serverBHex, saltHex: saltHex)
    }

    private func authenticationKey(secretMaterial: String, serverBHex: String, saltHex: String) throws -> Data {
        guard let serverB = BigUInt(serverBHex, radix: 16) else { throw HiveSRPError.invalidHex }
        let u = try Self.calculateU(a: largeA, b: serverB)
        let usernamePasswordHash = Self.sha256Hex(Data(secretMaterial.utf8))
        guard let x = BigUInt(Self.hexHash(Self.paddedHex(saltHex) + usernamePasswordHash), radix: 16) else {
            throw HiveSRPError.invalidHex
        }
        let gModPowX = Self.g.power(x, modulus: Self.n)
        let subtrahend = (Self.k * gModPowX) % Self.n
        let base: BigUInt
        if serverB >= subtrahend {
            base = (serverB - subtrahend) % Self.n
        } else {
            base = (serverB + Self.n - subtrahend) % Self.n
        }
        let exponent = smallA + u * x
        let s = base.power(exponent, modulus: Self.n)
        return Self.computeHKDF(
            ikm: try Self.dataFromPaddedHex(Self.paddedHex(s)),
            salt: try Self.dataFromPaddedHex(Self.paddedHex(u))
        )
    }

    static func calculateU(a: BigUInt, b: BigUInt) throws -> BigUInt {
        guard let u = BigUInt(hexHash(paddedHex(a) + paddedHex(b)), radix: 16) else {
            throw HiveSRPError.invalidHex
        }
        guard !u.isZero else { throw HiveSRPError.zeroU }
        return u
    }

    static func generateDeviceVerifier(deviceGroupKey: String, deviceKey: String, devicePassword: String, saltHex: String? = nil) throws -> (salt: String, verifier: String) {
        let salt: String
        if let saltHex {
            salt = paddedHex(saltHex)
        } else {
            salt = paddedHex(BigUInt(randomBytes(16)))
        }
        let combinedHash = sha256Hex(Data("\(deviceGroupKey)\(deviceKey):\(devicePassword)".utf8))
        guard let x = BigUInt(hexHash(salt + combinedHash), radix: 16) else {
            throw HiveSRPError.invalidHex
        }
        let verifier = paddedHex(g.power(x, modulus: n))
        return (salt, verifier)
    }

    static func passwordClaimSignature(hkdf: Data, prefix: String, username: String, secretBlockBase64: String, timestamp: String) -> Data? {
        guard let secretBlock = Data(base64Encoded: secretBlockBase64) else { return nil }
        var message = Data(prefix.utf8)
        message.append(Data(username.utf8))
        message.append(secretBlock)
        message.append(Data(timestamp.utf8))
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: hkdf)))
    }

    static func cognitoTimestamp(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM dd HH:mm:ss 'UTC' yyyy"
        let raw = formatter.string(from: date)
        return raw.replacingOccurrences(of: #" 0(\d) "#, with: " $1 ", options: .regularExpression)
    }

    static func randomDevicePassword() -> String {
        Self.randomBytes(40).base64EncodedString()
    }

    static func computeHKDF(ikm: Data, salt: Data) -> Data {
        let prk = Data(HMAC<SHA256>.authenticationCode(for: ikm, using: SymmetricKey(data: salt)))
        var info = hkdfInfo
        info.append(1)
        let output = Data(HMAC<SHA256>.authenticationCode(for: info, using: SymmetricKey(data: prk)))
        return output.prefix(16)
    }

    static func paddedHex(_ value: BigUInt) -> String {
        paddedHex(String(value, radix: 16))
    }

    static func paddedHex(_ hex: String) -> String {
        var result = hex.lowercased()
        if result.count % 2 == 1 {
            result = "0" + result
        } else if let first = result.first, "89abcdef".contains(first) {
            result = "00" + result
        }
        return result
    }

    static func hexHash(_ hex: String) -> String {
        guard let data = dataFromHexEven(hex) else { return "" }
        return sha256Hex(data)
    }

    static func sha256Hex(_ data: Data) -> String {
        Data(SHA256.hash(data: data)).hexString
    }

    static func dataFromPaddedHex(_ hex: String) throws -> Data {
        guard let data = dataFromHexEven(hex) else { throw HiveSRPError.invalidHex }
        return data
    }

    static func dataFromHexEven(_ hex: String) -> Data? {
        guard hex.count % 2 == 0 else { return nil }
        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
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
}
