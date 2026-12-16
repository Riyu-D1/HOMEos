import Foundation
import BigInt

/// Minimal NIST P-256 point arithmetic for TPAP's SPAKE2+ (RFC 9383).
///
/// CryptoKit on iOS 15 offers ECDH/ECDSA but no access to point addition or
/// scalar multiplication on arbitrary points, which SPAKE2+ needs. This uses
/// the already-pinned BigInt package in Jacobian coordinates. It is not
/// constant-time; the secret scalars are a fresh per-login ephemeral and
/// password-derived values used once per handshake on the LAN.
struct P256Point: Equatable, Sendable {
    static let p = BigUInt("ffffffff00000001000000000000000000000000ffffffffffffffffffffffff", radix: 16)!
    static let order = BigUInt("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551", radix: 16)!
    static let b = BigUInt("5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b", radix: 16)!
    static let generator = P256Point(
        x: BigUInt("6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296", radix: 16)!,
        y: BigUInt("4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5", radix: 16)!
    )
    static let identity = P256Point(x: 0, y: 0, z: 0)

    // Jacobian coordinates: affine (X/Z², Y/Z³); Z == 0 is the identity.
    private let x: BigUInt
    private let y: BigUInt
    private let z: BigUInt

    private init(x: BigUInt, y: BigUInt, z: BigUInt = 1) {
        self.x = x
        self.y = y
        self.z = z
    }

    var isIdentity: Bool { z.isZero }

    /// Decodes an uncompressed (`04‖x‖y`) or compressed (`02/03‖x`) SEC1
    /// point. Returns nil for the identity, off-curve or malformed input.
    init?(sec1 bytes: Data) {
        let bytes = Data(bytes)
        guard let prefix = bytes.first else { return nil }
        let p = Self.p
        switch (prefix, bytes.count) {
        case (0x04, 65):
            let x = BigUInt(bytes[1..<33])
            let y = BigUInt(bytes[33..<65])
            guard x < p, y < p, (y * y) % p == Self.curveRHS(x) else { return nil }
            self.init(x: x, y: y)
        case (0x02, 33), (0x03, 33):
            let x = BigUInt(bytes[1..<33])
            guard x < p else { return nil }
            let rhs = Self.curveRHS(x)
            // p ≡ 3 (mod 4), so a square root is rhs^((p+1)/4).
            var y = rhs.power((p + 1) / 4, modulus: p)
            guard (y * y) % p == rhs else { return nil }
            if (y.words.first ?? 0) & 1 != UInt(prefix & 1) {
                y = p - y
            }
            self.init(x: x, y: y)
        default:
            return nil
        }
    }

    /// The uncompressed SEC1 encoding. Must not be called on the identity.
    var uncompressed: Data {
        let (ax, ay) = affine()
        return Data([0x04]) + Self.fixed32(ax) + Self.fixed32(ay)
    }

    static func == (lhs: P256Point, rhs: P256Point) -> Bool {
        if lhs.isIdentity || rhs.isIdentity { return lhs.isIdentity == rhs.isIdentity }
        return lhs.affine() == rhs.affine()
    }

    static func + (lhs: P256Point, rhs: P256Point) -> P256Point {
        if lhs.isIdentity { return rhs }
        if rhs.isIdentity { return lhs }
        let z1z1 = mul(lhs.z, lhs.z)
        let z2z2 = mul(rhs.z, rhs.z)
        let u1 = mul(lhs.x, z2z2)
        let u2 = mul(rhs.x, z1z1)
        let s1 = mul(lhs.y, mul(rhs.z, z2z2))
        let s2 = mul(rhs.y, mul(lhs.z, z1z1))
        if u1 == u2 {
            return s1 == s2 ? lhs.doubled() : .identity
        }
        let h = sub(u2, u1)
        let r = sub(s2, s1)
        let hh = mul(h, h)
        let hhh = mul(h, hh)
        let v = mul(u1, hh)
        let x3 = sub(sub(mul(r, r), hhh), add(v, v))
        let y3 = sub(mul(r, sub(v, x3)), mul(s1, hhh))
        let z3 = mul(h, mul(lhs.z, rhs.z))
        return P256Point(x: x3, y: y3, z: z3)
    }

    static prefix func - (point: P256Point) -> P256Point {
        point.isIdentity ? point : P256Point(x: point.x, y: point.y.isZero ? 0 : p - point.y, z: point.z)
    }

    static func - (lhs: P256Point, rhs: P256Point) -> P256Point {
        lhs + (-rhs)
    }

    static func * (point: P256Point, scalar: BigUInt) -> P256Point {
        let k = scalar % order
        var result = P256Point.identity
        var bit = k.bitWidth
        while bit > 0 {
            bit -= 1
            result = result.doubled()
            if k[bitAt: bit] {
                result = result + point
            }
        }
        return result
    }

    private func doubled() -> P256Point {
        if isIdentity || y.isZero { return .identity }
        // dbl-2001-b for a = -3.
        let delta = Self.mul(z, z)
        let gamma = Self.mul(y, y)
        let beta = Self.mul(x, gamma)
        let t = Self.mul(Self.sub(x, delta), Self.add(x, delta))
        let alpha = Self.add(Self.add(t, t), t)
        let beta4 = Self.mul(4, beta)
        let x3 = Self.sub(Self.mul(alpha, alpha), Self.add(beta4, beta4))
        let yz = Self.add(y, z)
        let z3 = Self.sub(Self.sub(Self.mul(yz, yz), gamma), delta)
        let y3 = Self.sub(Self.mul(alpha, Self.sub(beta4, x3)), Self.mul(8, Self.mul(gamma, gamma)))
        return P256Point(x: x3, y: y3, z: z3)
    }

    private func affine() -> (BigUInt, BigUInt) {
        let p = Self.p
        guard let zInverse = z.inverse(p) else { return (0, 0) }
        let zInverse2 = Self.mul(zInverse, zInverse)
        return (Self.mul(x, zInverse2), Self.mul(y, Self.mul(zInverse2, zInverse)))
    }

    private static func curveRHS(_ x: BigUInt) -> BigUInt {
        sub(add(mul(mul(x, x), x), b), mul(3, x))
    }

    private static func mul(_ a: BigUInt, _ b: BigUInt) -> BigUInt { (a * b) % p }
    private static func add(_ a: BigUInt, _ b: BigUInt) -> BigUInt { (a + b) % p }
    private static func sub(_ a: BigUInt, _ b: BigUInt) -> BigUInt { a >= b ? a - b : p - (b - a) }

    static func fixed32(_ value: BigUInt) -> Data {
        let bytes = value.serialize()
        return Data(repeating: 0, count: max(0, 32 - bytes.count)) + bytes
    }
}

extension BigUInt {
    fileprivate subscript(bitAt index: Int) -> Bool {
        let wordBits = UInt.bitWidth
        let wordIndex = index / wordBits
        guard wordIndex < words.count else { return false }
        return (words[wordIndex] >> UInt(index % wordBits)) & 1 == 1
    }
}
