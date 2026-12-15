import Foundation

struct HiveAPIClient: Sendable {
    let httpClient: any HTTPClient
    var baseURL: URL = URL(string: "https://beekeeper.hivehome.com/1.0")!
    var timeoutInterval: TimeInterval = 5

    func getAll(idToken: String) async throws -> JSONValue {
        let url = baseURL.appendingPathComponent("nodes/all").appending(queryItems: [
            URLQueryItem(name: "products", value: "true"),
            URLQueryItem(name: "devices", value: "true"),
            URLQueryItem(name: "actions", value: "true")
        ])
        return try await send(HTTPRequest(url: url, method: .get, headers: headers(idToken: idToken), timeoutInterval: timeoutInterval), context: "nodes/all")
    }

    func setStateJSON(idToken: String, nodeType: String, nodeID: String, fields: [String: JSONValue]) async throws -> JSONValue {
        let url = baseURL.appendingPathComponent("nodes/\(nodeType)/\(nodeID)")
        let body = JSONValue.object(fields)
        var requestHeaders = headers(idToken: idToken)
        requestHeaders["content-type"] = "application/json"
        let request = HTTPRequest(
            url: url,
            method: .post,
            headers: requestHeaders,
            body: try body.encodedData(),
            timeoutInterval: timeoutInterval
        )
        return try await send(request, context: "nodes/\(nodeType)/\(nodeID)")
    }

    func getHolidayMode(idToken: String) async throws -> JSONValue {
        let url = baseURL.appendingPathComponent("holiday-mode")
        return try await send(HTTPRequest(url: url, method: .get, headers: headers(idToken: idToken), timeoutInterval: timeoutInterval), context: "holiday-mode")
    }

    func setHolidayMode(idToken: String, startMilliseconds: Int, endMilliseconds: Int, temperature: Double) async throws -> JSONValue {
        let url = baseURL.appendingPathComponent("holiday-mode")
        // Behavioural evidence: MIT-licensed Pyhass/Pyhive PRs #149/#194 describe
        // POST /1.0/holiday-mode with epoch-millisecond start/end plus temperature.
        let body = JSONValue.object([
            "start": .number(Double(startMilliseconds)),
            "end": .number(Double(endMilliseconds)),
            "temperature": .number(temperature)
        ])
        let request = HTTPRequest(
            url: url,
            method: .post,
            headers: headers(idToken: idToken),
            body: try body.encodedData(),
            timeoutInterval: timeoutInterval
        )
        return try await send(request, context: "holiday-mode", allowsEmptyBody: true)
    }

    func cancelHolidayMode(idToken: String) async throws -> JSONValue {
        let url = baseURL.appendingPathComponent("holiday-mode")
        // Pyhass/Pyhive PRs #149/#194 use DELETE with an empty JSON object body.
        let body = JSONValue.object([:])
        let request = HTTPRequest(
            url: url,
            method: .delete,
            headers: headers(idToken: idToken),
            body: try body.encodedData(),
            timeoutInterval: timeoutInterval
        )
        return try await send(request, context: "holiday-mode", allowsEmptyBody: true)
    }

    private func send(_ request: HTTPRequest, context: String, allowsEmptyBody: Bool = false) async throws -> JSONValue {
        let response: HTTPResponse
        do {
            response = try await httpClient.send(request)
        } catch HTTPClientError.timeout(let message) {
            throw HiveError.network(message)
        } catch {
            throw HiveError.network(error.localizedDescription)
        }
        if response.statusCode == 401 || response.statusCode == 403 {
            throw HiveError.unauthorized
        }
        guard (200..<300).contains(response.statusCode) else {
            let body = String(data: response.body.prefix(200), encoding: .utf8) ?? ""
            throw HiveError.api("\(context) returned HTTP \(response.statusCode): \(body)")
        }
        let bodyText = String(data: response.body, encoding: .utf8)
        let bodyIsEmpty = response.body.isEmpty || bodyText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
        if bodyIsEmpty && allowsEmptyBody {
            return .object([:])
        }
        guard let json = try? JSONValue.decode(data: response.body) else {
            throw HiveError.invalidResponse("\(context) did not return JSON")
        }
        return json
    }

    private func headers(idToken: String) -> [String: String] {
        [
            "content-type": "application/json",
            "Accept": "*/*",
            "Authorization": idToken,
            "User-Agent": "Hive/12.04.0 iOS/18.3.1 Apple"
        ]
    }
}

private extension URL {
    func appending(queryItems: [URLQueryItem]) -> URL {
        var components = URLComponents(url: self, resolvingAgainstBaseURL: false)
        components?.queryItems = queryItems
        return components?.url ?? self
    }
}
