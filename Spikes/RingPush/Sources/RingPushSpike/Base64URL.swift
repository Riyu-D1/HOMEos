import Foundation

public enum Base64URL {
    public static func decode(_ value: String) throws -> Data {
        var normalized = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = normalized.count % 4
        if remainder != 0 {
            normalized += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: normalized) else {
            throw RingPushSpikeError.invalidBase64URL
        }
        return data
    }

    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: "="))
    }
}

public enum RingPushSpikeError: Error, Sendable, Equatable {
    case invalidBase64URL
    case invalidWebPushKeyMaterial
    case invalidWebPushPadding
    case truncatedWebPushMessage
    case missingWebPushHeaderParameter
    case invalidProtobufWireType
    case truncatedProtobufMessage
    case missingRequiredProtobufField
    case invalidNetworkPort
}
