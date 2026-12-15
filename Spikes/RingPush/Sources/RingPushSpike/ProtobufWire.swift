import Foundation

/// Minimal proto2 wire-format support for the handful of FCM/MCS messages the
/// Ring listener needs. It intentionally exposes raw length-delimited values;
/// callers decide whether those values are strings, bytes or nested messages.
public enum ProtoWireType: UInt8, Sendable {
    case varint = 0
    case fixed64 = 1
    case lengthDelimited = 2
    case fixed32 = 5
}

public enum ProtoWireValue: Sendable, Equatable {
    case varint(UInt64)
    case fixed64(UInt64)
    case lengthDelimited(Data)
    case fixed32(UInt32)
}

public struct ProtoField: Sendable, Equatable {
    public var number: Int
    public var value: ProtoWireValue

    public init(number: Int, value: ProtoWireValue) {
        self.number = number
        self.value = value
    }
}

public struct ProtoWriter: Sendable, Equatable {
    public private(set) var data = Data()

    public init() {}

    public mutating func writeVarintField(_ number: Int, _ value: UInt64) {
        writeKey(number, .varint)
        writeRawVarint(value)
    }

    public mutating func writeBoolField(_ number: Int, _ value: Bool) {
        writeVarintField(number, value ? 1 : 0)
    }

    public mutating func writeFixed64Field(_ number: Int, _ value: UInt64) {
        writeKey(number, .fixed64)
        for shift in stride(from: 0, through: 56, by: 8) {
            data.append(UInt8((value >> UInt64(shift)) & 0xff))
        }
    }

    public mutating func writeLengthDelimitedField(_ number: Int, _ value: Data) {
        writeKey(number, .lengthDelimited)
        writeRawVarint(UInt64(value.count))
        data.append(value)
    }

    public mutating func writeStringField(_ number: Int, _ value: String) {
        writeLengthDelimitedField(number, Data(value.utf8))
    }

    public mutating func writeMessageField(_ number: Int, _ value: ProtoWriter) {
        writeLengthDelimitedField(number, value.data)
    }

    public mutating func writeRawVarint(_ value: UInt64) {
        var remaining = value
        while true {
            var byte = UInt8(remaining & 0x7f)
            remaining >>= 7
            if remaining != 0 {
                byte |= 0x80
            }
            data.append(byte)
            if remaining == 0 {
                return
            }
        }
    }

    private mutating func writeKey(_ number: Int, _ type: ProtoWireType) {
        writeRawVarint(UInt64(number << 3) | UInt64(type.rawValue))
    }
}

public enum ProtoReader {
    public static func parse(_ data: Data) throws -> [ProtoField] {
        var reader = Cursor(data: data)
        var fields: [ProtoField] = []
        while !reader.isAtEnd {
            let key = try reader.readVarint()
            let number = Int(key >> 3)
            guard let type = ProtoWireType(rawValue: UInt8(key & 0x7)), number > 0 else {
                throw RingPushSpikeError.invalidProtobufWireType
            }
            let value: ProtoWireValue
            switch type {
            case .varint:
                value = .varint(try reader.readVarint())
            case .fixed64:
                value = .fixed64(try reader.readFixed64())
            case .lengthDelimited:
                let length = try reader.readVarint()
                guard length <= UInt64(Int.max) else {
                    throw RingPushSpikeError.truncatedProtobufMessage
                }
                value = .lengthDelimited(try reader.readBytes(Int(length)))
            case .fixed32:
                value = .fixed32(try reader.readFixed32())
            }
            fields.append(ProtoField(number: number, value: value))
        }
        return fields
    }

    public static func varintLengthPrefixedPayloadLength(
        _ data: Data,
        startingAt index: Data.Index
    ) throws -> (length: Int, nextIndex: Data.Index) {
        var cursor = Cursor(data: data, index: index)
        let length = try cursor.readVarint()
        guard length <= UInt64(Int.max) else {
            throw RingPushSpikeError.truncatedProtobufMessage
        }
        return (Int(length), cursor.index)
    }

    private struct Cursor {
        let data: Data
        var index: Data.Index

        init(data: Data, index: Data.Index? = nil) {
            self.data = data
            self.index = index ?? data.startIndex
        }

        var isAtEnd: Bool {
            index >= data.endIndex
        }

        mutating func readByte() throws -> UInt8 {
            guard index < data.endIndex else {
                throw RingPushSpikeError.truncatedProtobufMessage
            }
            let byte = data[index]
            index = data.index(after: index)
            return byte
        }

        mutating func readBytes(_ count: Int) throws -> Data {
            guard count >= 0, data.distance(from: index, to: data.endIndex) >= count else {
                throw RingPushSpikeError.truncatedProtobufMessage
            }
            let end = data.index(index, offsetBy: count)
            let result = data[index..<end]
            index = end
            return Data(result)
        }

        mutating func readVarint() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            for _ in 0..<10 {
                let byte = try readByte()
                result |= UInt64(byte & 0x7f) << shift
                if byte & 0x80 == 0 {
                    return result
                }
                shift += 7
            }
            throw RingPushSpikeError.invalidProtobufWireType
        }

        mutating func readFixed64() throws -> UInt64 {
            let bytes = try readBytes(8)
            var result: UInt64 = 0
            for (offset, byte) in bytes.enumerated() {
                result |= UInt64(byte) << UInt64(offset * 8)
            }
            return result
        }

        mutating func readFixed32() throws -> UInt32 {
            let bytes = try readBytes(4)
            var result: UInt32 = 0
            for (offset, byte) in bytes.enumerated() {
                result |= UInt32(byte) << UInt32(offset * 8)
            }
            return result
        }
    }
}

public extension Array where Element == ProtoField {
    func values(for number: Int) -> [ProtoWireValue] {
        filter { $0.number == number }.map(\.value)
    }

    func firstVarint(_ number: Int) -> UInt64? {
        values(for: number).compactMap { value in
            if case let .varint(result) = value { return result }
            return nil
        }.first
    }

    func firstFixed64(_ number: Int) -> UInt64? {
        values(for: number).compactMap { value in
            if case let .fixed64(result) = value { return result }
            return nil
        }.first
    }

    func firstLengthDelimited(_ number: Int) -> Data? {
        values(for: number).compactMap { value in
            if case let .lengthDelimited(result) = value { return result }
            return nil
        }.first
    }

    func firstString(_ number: Int) -> String? {
        firstLengthDelimited(number).flatMap { String(data: $0, encoding: .utf8) }
    }
}
