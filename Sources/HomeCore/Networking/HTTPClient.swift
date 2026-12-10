import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
}

public struct HTTPRequest: Sendable {
    public var url: URL
    public var method: HTTPMethod
    public var headers: [String: String]
    public var body: Data?
    public var timeoutInterval: TimeInterval

    public init(url: URL, method: HTTPMethod = .get, headers: [String: String] = [:], body: Data? = nil, timeoutInterval: TimeInterval = 10) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeoutInterval = timeoutInterval
    }
}

public struct HTTPResponse: Sendable {
    public var statusCode: Int
    public var headers: [String: String]
    public var body: Data

    public init(statusCode: Int, headers: [String: String], body: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }
}

public enum HTTPClientError: Error, Equatable, Sendable {
    case invalidURLResponse
    case timeout(String)
    case transport(String)
}

public protocol HTTPClient: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

public struct URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url, timeoutInterval: request.timeoutInterval)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpBody = request.body
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }

        do {
            let (data, response) = try await session.data(for: urlRequest)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw HTTPClientError.invalidURLResponse
            }
            var headers: [String: String] = [:]
            for (key, value) in httpResponse.allHeaderFields {
                headers[String(describing: key).lowercased()] = String(describing: value)
            }
            return HTTPResponse(statusCode: httpResponse.statusCode, headers: headers, body: data)
        } catch let error as HTTPClientError {
            throw error
        } catch let error as URLError {
            if error.code == .timedOut {
                throw HTTPClientError.timeout(error.localizedDescription)
            }
            throw HTTPClientError.transport(error.localizedDescription)
        } catch {
            throw HTTPClientError.transport(error.localizedDescription)
        }
    }
}

public extension HTTPRequest {
    static func json(url: URL, method: HTTPMethod = .post, value: some Encodable, headers: [String: String] = [:], timeoutInterval: TimeInterval = 10) throws -> HTTPRequest {
        var requestHeaders = headers
        requestHeaders["content-type"] = "application/json"
        return HTTPRequest(url: url, method: method, headers: requestHeaders, body: try JSONEncoder().encode(value), timeoutInterval: timeoutInterval)
    }
}

public extension HTTPResponse {
    func jsonObject() throws -> Any {
        try JSONSerialization.jsonObject(with: body)
    }

    func decodeJSON<T: Decodable>(_ type: T.Type = T.self, decoder: JSONDecoder = JSONDecoder()) throws -> T {
        try decoder.decode(T.self, from: body)
    }
}
