import Foundation


public enum AICredentialKeys {
    public static let openAIAPIKey = CredentialKey(rawValue: "homeos.ai.openai.api-key")
    public static let anthropicAPIKey = CredentialKey(rawValue: "homeos.ai.anthropic.api-key")
}

public enum AISettingsKeys {
    public static let provider = "ai.provider"
    public static let openAIModel = "ai.openai.model"
    public static let openAIEndpoint = "ai.openai.endpoint"
    public static let anthropicModel = "ai.anthropic.model"
}

public struct AICapabilityDescriptor: Hashable, Codable, Sendable {
    public var kind: String
    public var constraints: [String: JSONValue]

    public init(kind: String, constraints: [String: JSONValue] = [:]) {
        self.kind = kind
        self.constraints = constraints
    }
}

public struct AIExposedDevice: Hashable, Codable, Sendable {
    public var reference: String
    public var name: String
    public var roomName: String?
    public var integrationKind: String
    public var capabilities: [AICapabilityDescriptor]
    public var state: [String: JSONValue]
    public var connectivity: String
    public var isReachable: Bool
    public var isStale: Bool
}

public struct AIExposedRoom: Hashable, Codable, Sendable {
    public var reference: String
    public var name: String
}

public struct AIAdapterHealthSnapshot: Hashable, Codable, Sendable {
    public var integrationKind: String
    public var state: String
}

public struct AIHomeSnapshot: Hashable, Codable, Sendable {
    public var generatedAt: Date
    public var homes: [String]
    public var rooms: [AIExposedRoom]
    public var devices: [AIExposedDevice]
    public var adapterHealth: [AIAdapterHealthSnapshot]
}

public struct AIProviderCommand: Hashable, Codable, Sendable {
    public var device: String
    public var command: JSONValue

    public init(device: String, command: JSONValue) {
        self.device = device
        self.command = command
    }
}

public struct AIProviderProposal: Hashable, Codable, Sendable {
    public var summary: String
    public var commands: [AIProviderCommand]

    public init(summary: String, commands: [AIProviderCommand] = []) {
        self.summary = summary
        self.commands = commands
    }
}

public protocol AICommandProvider: Sendable {
    func proposeCommands(prompt: String, snapshot: AIHomeSnapshot) async throws -> AIProviderProposal
}

public enum AIProviderError: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidResponse(String)
    case httpStatus(Int, String)

    public var description: String {
        switch self {
        case .invalidResponse(let message): return message
        case .httpStatus(let status, let message): return "AI provider returned HTTP \(status): \(message)"
        }
    }
}

public struct AIAction: Hashable, Codable, Sendable {
    public var deviceID: DeviceID
    public var deviceName: String
    public var roomName: String?
    public var command: DeviceCommand

    public init(deviceID: DeviceID, deviceName: String, roomName: String? = nil, command: DeviceCommand) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.roomName = roomName
        self.command = command
    }
}

public enum AIConfirmationStatus: String, Codable, Sendable {
    case pending
    case approved
    case rejected
    case expired
}

public struct AIPendingConfirmation: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var expiresAt: Date
    public var summary: String
    public var commands: [AIAction]
    public var status: AIConfirmationStatus

    public init(id: UUID = UUID(), createdAt: Date, expiresAt: Date, summary: String, commands: [AIAction], status: AIConfirmationStatus = .pending) {
        self.id = id
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.summary = summary
        self.commands = commands
        self.status = status
    }
}

public enum AICommandProposalOutcome: Sendable {
    case executed(summary: String, results: [CommandResult])
    case confirmationRequired(AIPendingConfirmation)
}

public enum AICommandParseError: Error, Equatable, Sendable, CustomStringConvertible {
    case missingType
    case unsupportedType(String)
    case missingField(String)
    case invalidField(String)

    public var description: String {
        switch self {
        case .missingType: return "AI command is missing type"
        case .unsupportedType(let type): return "Unsupported AI command type \(type)"
        case .missingField(let field): return "AI command is missing \(field)"
        case .invalidField(let field): return "AI command has invalid \(field)"
        }
    }
}

public enum AICommandParser {
    public static func parse(_ value: JSONValue) throws -> DeviceCommand {
        guard let type = value["type"]?.stringValue else { throw AICommandParseError.missingType }
        switch type {
        case "setPower":
            return .setPower(try requiredBool(value, "value"))
        case "setBrightness":
            return .setBrightness(percent: try requiredInt(value, "percent"))
        case "setColorHSV":
            return .setColorHSV(
                hue: try requiredInt(value, "hue"),
                saturation: try requiredInt(value, "saturation"),
                brightness: try optionalInt(value, "brightness")
            )
        case "setColorTemperature":
            return .setColorTemperature(kelvin: try requiredInt(value, "kelvin"), brightness: try optionalInt(value, "brightness"))
        case "setLightEffect":
            return .setLightEffect(effectID: try requiredString(value, "effectID"))
        case "clearLightEffect":
            return .clearLightEffect
        case "setThermostatSetpoint":
            return .setThermostatSetpoint(celsius: try requiredDouble(value, "celsius"))
        case "setThermostatMode":
            guard let mode = ThermostatMode(rawValue: try requiredString(value, "mode")) else {
                throw AICommandParseError.invalidField("mode")
            }
            return .setThermostatMode(mode)
        case "startHeatingBoost":
            return .startHeatingBoost(minutes: try requiredInt(value, "minutes"), targetCelsius: try requiredDouble(value, "targetCelsius"))
        case "stopHeatingBoost":
            return .stopHeatingBoost
        case "setHeatOnDemand":
            return .setHeatOnDemand(try requiredBool(value, "value"))
        case "setHotWaterMode":
            guard let mode = HotWaterMode(rawValue: try requiredString(value, "mode")) else {
                throw AICommandParseError.invalidField("mode")
            }
            return .setHotWaterMode(mode)
        case "startHotWaterBoost":
            return .startHotWaterBoost(minutes: try requiredInt(value, "minutes"))
        case "stopHotWaterBoost":
            return .stopHotWaterBoost
        case "setCameraLight":
            return .setCameraLight(try requiredBool(value, "value"))
        case "setSiren":
            return .setSiren(try requiredBool(value, "value"))
        default:
            throw AICommandParseError.unsupportedType(type)
        }
    }

    private static func requiredString(_ value: JSONValue, _ field: String) throws -> String {
        guard let string = value[field]?.stringValue, !string.isEmpty else { throw AICommandParseError.missingField(field) }
        return string
    }

    private static func requiredBool(_ value: JSONValue, _ field: String) throws -> Bool {
        guard let bool = value[field]?.boolValue else { throw AICommandParseError.missingField(field) }
        return bool
    }

    private static func optionalInt(_ value: JSONValue, _ field: String) throws -> Int? {
        guard let raw = value[field] else { return nil }
        guard let int = raw.intValue else { throw AICommandParseError.invalidField(field) }
        return int
    }

    private static func requiredInt(_ value: JSONValue, _ field: String) throws -> Int {
        guard let int = value[field]?.intValue else { throw AICommandParseError.missingField(field) }
        return int
    }

    private static func requiredDouble(_ value: JSONValue, _ field: String) throws -> Double {
        guard let double = value[field]?.doubleValue else { throw AICommandParseError.missingField(field) }
        return double
    }
}
