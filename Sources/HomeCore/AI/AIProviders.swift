import Foundation

enum AIProviderSupport {
    static let systemPrompt = """
    You are the command planner for HOMEos, a privacy-sensitive smart-home controller.
    Return only one JSON object with this exact shape:
    {"summary":"short user-facing summary","commands":[{"device":"device reference","command":{"type":"setPower","value":true}}]}

    Use only device reference values present in the supplied redacted snapshot. Never invent devices or references. Do not ask for or output credentials, tokens, native device IDs, serials, network addresses, or other secrets. If the request is informational, ambiguous, impossible, or unsupported, return an empty commands array and explain in summary.

    Supported command JSON shapes:
    {"type":"setPower","value":true}
    {"type":"setBrightness","percent":60}
    {"type":"setColorHSV","hue":120,"saturation":80,"brightness":55}
    {"type":"setColorTemperature","kelvin":4000}
    {"type":"setLightEffect","effectID":"effect id"}
    {"type":"clearLightEffect"}
    {"type":"setThermostatSetpoint","celsius":21.0}
    {"type":"setThermostatMode","mode":"schedule|manual|heat|off"}
    {"type":"startHeatingBoost","minutes":30,"targetCelsius":22.0}
    {"type":"stopHeatingBoost"}
    {"type":"setHeatOnDemand","value":true}
    {"type":"setHotWaterMode","mode":"schedule|manual|off"}
    {"type":"startHotWaterBoost","minutes":30}
    {"type":"stopHotWaterBoost"}
    {"type":"setCameraLight","value":true}
    {"type":"setSiren","value":false}

    Prefer the fewest commands that satisfy the request. Do not control unavailable, unreachable, or stale devices unless the user explicitly asks to try anyway. For Hive devices, never include brightness in setColorTemperature; use a separate setBrightness command when brightness also needs to change.
    """

    static func validateEndpoint(_ endpoint: URL) throws {
        guard endpoint.scheme?.lowercased() == "https" else {
            throw AIProviderError.invalidResponse("AI provider endpoint must use HTTPS")
        }
        guard endpoint.host?.isEmpty == false else {
            throw AIProviderError.invalidResponse("AI provider endpoint must include a host")
        }
    }

    static func userContent(prompt: String, snapshot: AIHomeSnapshot) throws -> String {
        let snapshotJSON = try JSONEncoder().encode(snapshot)
        let snapshotText = String(decoding: snapshotJSON, as: UTF8.self)
        return """
        User request:
        \(prompt)

        Redacted home snapshot JSON:
        \(snapshotText)
        """
    }

    static func proposal(fromText text: String) throws -> AIProviderProposal {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            cleaned = cleaned.replacingOccurrences(of: "```json", with: "")
            cleaned = cleaned.replacingOccurrences(of: "```", with: "")
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let data = cleaned.data(using: .utf8) else {
            throw AIProviderError.invalidResponse("AI provider returned non-UTF8 JSON")
        }
        do {
            return try JSONDecoder().decode(AIProviderProposal.self, from: data)
        } catch {
            throw AIProviderError.invalidResponse("AI provider returned malformed command JSON")
        }
    }

    static func validateStatus(_ response: HTTPResponse) throws {
        guard (200..<300).contains(response.statusCode) else {
            let body = String(decoding: response.body.prefix(300), as: UTF8.self)
            throw AIProviderError.httpStatus(response.statusCode, body)
        }
    }
}

public struct OpenAICompatibleAIProvider: AICommandProvider {
    public var endpoint: URL
    public var model: String
    private let apiKey: String?
    private let httpClient: any HTTPClient

    public init(endpoint: URL = URL(string: "https://api.openai.com/v1/chat/completions")!, model: String, apiKey: String?, httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.endpoint = endpoint
        self.model = model
        self.apiKey = apiKey
        self.httpClient = httpClient
    }

    public func proposeCommands(prompt: String, snapshot: AIHomeSnapshot) async throws -> AIProviderProposal {
        try AIProviderSupport.validateEndpoint(endpoint)
        let userContent = try AIProviderSupport.userContent(prompt: prompt, snapshot: snapshot)
        let payload = JSONValue.object([
            "model": .string(model),
            "temperature": .number(0),
            "response_format": .object(["type": .string("json_object")]),
            "messages": .array([
                .object(["role": .string("system"), "content": .string(AIProviderSupport.systemPrompt)]),
                .object(["role": .string("user"), "content": .string(userContent)])
            ])
        ])
        var headers = ["content-type": "application/json"]
        if let apiKey, !apiKey.isEmpty {
            headers["authorization"] = "Bearer \(apiKey)"
        }
        let request = HTTPRequest(url: endpoint, method: .post, headers: headers, body: try payload.encodedData(), timeoutInterval: 30)
        let response = try await httpClient.send(request)
        try AIProviderSupport.validateStatus(response)
        let object = try JSONValue.decode(data: response.body)
        guard let firstChoice = object["choices"]?.arrayValue?.first,
              let content = firstChoice["message"]?["content"]?.stringValue else {
            throw AIProviderError.invalidResponse("OpenAI-compatible response did not contain message content")
        }
        return try AIProviderSupport.proposal(fromText: content)
    }
}

public struct AnthropicAIProvider: AICommandProvider {
    public var endpoint: URL
    public var model: String
    public var maxTokens: Int
    private let apiKey: String
    private let httpClient: any HTTPClient

    public init(endpoint: URL = URL(string: "https://api.anthropic.com/v1/messages")!, model: String, apiKey: String, maxTokens: Int = 1200, httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.endpoint = endpoint
        self.model = model
        self.apiKey = apiKey
        self.maxTokens = maxTokens
        self.httpClient = httpClient
    }

    public func proposeCommands(prompt: String, snapshot: AIHomeSnapshot) async throws -> AIProviderProposal {
        try AIProviderSupport.validateEndpoint(endpoint)
        let userContent = try AIProviderSupport.userContent(prompt: prompt, snapshot: snapshot)
        let payload = JSONValue.object([
            "model": .string(model),
            "max_tokens": .number(Double(maxTokens)),
            "temperature": .number(0),
            "system": .string(AIProviderSupport.systemPrompt),
            "messages": .array([
                .object(["role": .string("user"), "content": .string(userContent)])
            ])
        ])
        let request = HTTPRequest(
            url: endpoint,
            method: .post,
            headers: [
                "content-type": "application/json",
                "x-api-key": apiKey,
                "anthropic-version": "2023-06-01"
            ],
            body: try payload.encodedData(),
            timeoutInterval: 30
        )
        let response = try await httpClient.send(request)
        try AIProviderSupport.validateStatus(response)
        let object = try JSONValue.decode(data: response.body)
        guard let firstContent = object["content"]?.arrayValue?.first,
              firstContent["type"]?.stringValue == "text",
              let text = firstContent["text"]?.stringValue else {
            throw AIProviderError.invalidResponse("Anthropic response did not contain text content")
        }
        return try AIProviderSupport.proposal(fromText: text)
    }
}
