import Foundation

enum TapoXorEncryption {
    static let initialKey: UInt8 = 171

    static func encrypt(_ plaintext: Data, includeLengthPrefix: Bool = true) -> Data {
        var key = initialKey
        var encrypted = Data()
        encrypted.reserveCapacity(plaintext.count + (includeLengthPrefix ? 4 : 0))
        if includeLengthPrefix {
            var length = UInt32(plaintext.count).bigEndian
            encrypted.append(Data(bytes: &length, count: 4))
        }
        for byte in plaintext {
            key ^= byte
            encrypted.append(key)
        }
        return encrypted
    }

    static func decrypt(_ ciphertext: Data) -> Data {
        var key = initialKey
        var plaintext = Data()
        plaintext.reserveCapacity(ciphertext.count)
        for byte in ciphertext {
            plaintext.append(key ^ byte)
            key = byte
        }
        return plaintext
    }
}

enum CRC32 {
    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffffffff
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                let mask: UInt32 = (crc & 1) == 1 ? 0xedb88320 : 0
                crc = (crc >> 1) ^ mask
            }
        }
        return crc ^ 0xffffffff
    }
}

struct TapoDiscoveryQuery {
    static func aesQuery(publicKeyPEM: String, secret: UInt32) throws -> Data {
        let payloadObject = JSONValue.object([
            "params": .object(["rsa_key": .string(publicKeyPEM)])
        ])
        let payload = try payloadObject.encodedData()
        var query = Data()
        query.append(2)
        query.append(0)
        appendBigEndian(UInt16(1), to: &query)
        appendBigEndian(UInt16(payload.count), to: &query)
        query.append(17)
        query.append(0)
        appendBigEndian(secret, to: &query)
        appendBigEndian(UInt32(0x5a6b7c8d), to: &query)
        query.append(payload)
        let crc = CRC32.checksum(query)
        query.replaceSubrange(12..<16, with: bigEndianBytes(crc))
        return query
    }

    private static func appendBigEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var bigEndian = value.bigEndian
        data.append(Data(bytes: &bigEndian, count: MemoryLayout<T>.size))
    }

    private static func bigEndianBytes<T: FixedWidthInteger>(_ value: T) -> Data {
        var bigEndian = value.bigEndian
        return Data(bytes: &bigEndian, count: MemoryLayout<T>.size)
    }
}
