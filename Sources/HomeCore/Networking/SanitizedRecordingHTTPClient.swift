import CryptoKit
import Foundation

struct HTTPCaptureRecord: Codable, Sendable {
    var timestamp: Date
    var method: String
    var url: String
    var statusCode: Int?
    var requestHeaders: [String: String]
    var requestBody: String?
    var responseHeaders: [String: String]?
    var responseBody: String?
    var error: String?
}

actor SanitizedHTTPCaptureStore {
    private let handle: FileHandle
    private let encoder = JSONEncoder()

    init(directoryURL: URL) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fileURL = directoryURL.appendingPathComponent("http-capture.jsonl")
        let descriptor = Darwin.open(fileURL.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else {
            throw Self.posixError()
        }
        do {
            guard fchmod(descriptor, 0o600) == 0 else {
                throw Self.posixError()
            }
        } catch {
            close(descriptor)
            throw error
        }
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        encoder.dateEncodingStrategy = .iso8601
    }

    func append(_ record: HTTPCaptureRecord) throws {
        var data = try encoder.encode(record)
        data.append(UInt8(ascii: "\n"))
        try handle.write(contentsOf: data)
    }

    private static func posixError() -> NSError {
        let code = errno
        return NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(code))])
    }
}

public struct SanitizedRecordingHTTPClient: HTTPClient {
    private let wrapped: any HTTPClient
    private let store: SanitizedHTTPCaptureStore
    private let dateProvider: @Sendable () -> Date

    public init(
        wrapping: any HTTPClient = URLSessionHTTPClient(),
        directoryURL: URL,
        dateProvider: @escaping @Sendable () -> Date = Date.init
    ) throws {
        wrapped = wrapping
        store = try SanitizedHTTPCaptureStore(directoryURL: directoryURL)
        self.dateProvider = dateProvider
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let response: HTTPResponse
        do {
            response = try await wrapped.send(request)
        } catch {
            try await store.append(record(for: request, response: nil, error: error))
            throw error
        }
        try await store.append(record(for: request, response: response, error: nil))
        return response
    }

    private func record(for request: HTTPRequest, response: HTTPResponse?, error: Error?) -> HTTPCaptureRecord {
        HTTPCaptureRecord(
            timestamp: dateProvider(),
            method: request.method.rawValue,
            url: HTTPCaptureSanitizer.sanitizedURL(request.url),
            statusCode: response?.statusCode,
            requestHeaders: HTTPCaptureSanitizer.sanitizedHeaders(request.headers),
            requestBody: HTTPCaptureSanitizer.sanitizedBody(request.body, contentType: headerValue("content-type", in: request.headers)),
            responseHeaders: response.map { HTTPCaptureSanitizer.sanitizedHeaders($0.headers) },
            responseBody: response.flatMap { HTTPCaptureSanitizer.sanitizedBody($0.body, contentType: headerValue("content-type", in: $0.headers)) },
            error: error.map { HTTPCaptureSanitizer.sanitizePlainText(String(describing: $0)) }
        )
    }

    private func headerValue(_ name: String, in headers: [String: String]) -> String? {
        headers.first { $0.key.lowercased() == name }?.value
    }
}

enum HTTPCaptureSanitizer {
    static func sanitizedHeaders(_ headers: [String: String]) -> [String: String] {
        var output: [String: String] = [:]
        for (name, value) in headers {
            output[name] = isSensitiveKey(name) ? "<redacted>" : sanitizeScalar(value, key: name)
        }
        return output
    }

    static func sanitizedURL(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "<invalid-url>" }
        if let host = components.host, isIPAddressLiteral(host) {
            components.host = "redacted-ip"
        }
        if components.user != nil || components.password != nil {
            components.user = nil
            components.password = nil
        }
        if components.fragment != nil {
            components.fragment = "<redacted-fragment>"
        }
        components.path = components.path.split(separator: "/", omittingEmptySubsequences: false).map { segment in
            sanitizePathSegment(String(segment).removingPercentEncoding ?? String(segment))
        }.joined(separator: "/")
        components.queryItems = components.queryItems?.map { item in
            URLQueryItem(name: item.name, value: item.value.map { rawValue in
                let value = rawValue.removingPercentEncoding ?? rawValue
                return sanitizeScalar(value, key: item.name)
            })
        }
        return components.string ?? "<invalid-url>"
    }

    static func sanitizedBody(_ data: Data?, contentType: String?) -> String? {
        guard let data, !data.isEmpty else { return nil }
        let type = contentType?.lowercased() ?? ""
        if type.hasPrefix("image/") || type.hasPrefix("audio/") || type.hasPrefix("video/") || type.contains("octet-stream") {
            return "<binary \(data.count) bytes omitted>"
        }
        if type.contains("json"), let object = try? JSONSerialization.jsonObject(with: data) {
            return canonicalJSON(sanitizeJSONObject(object, key: nil)) ?? "<redacted JSON body>"
        }
        if type.contains("x-www-form-urlencoded"), let text = String(data: data, encoding: .utf8) {
            return sanitizeFormEncoded(text)
        }
        if let text = String(data: data, encoding: .utf8), data.count <= 100_000 {
            if let object = try? JSONSerialization.jsonObject(with: data), JSONSerialization.isValidJSONObject(object) {
                return canonicalJSON(sanitizeJSONObject(object, key: nil)) ?? "<redacted JSON body>"
            }
            return sanitizePlainText(text)
        }
        return "<binary \(data.count) bytes omitted>"
    }

    private static func sanitizeJSONObject(_ value: Any, key: String?) -> Any {
        if let key, isSensitiveKey(key) { return "<redacted>" }
        if let object = value as? [String: Any] {
            var output: [String: Any] = [:]
            for (childKey, childValue) in object {
                output[childKey] = sanitizeJSONObject(childValue, key: childKey)
            }
            return output
        }
        if let array = value as? [Any] {
            return array.map { sanitizeJSONObject($0, key: key) }
        }
        if let string = value as? String {
            if let key, isSensitiveKey(key) { return "<redacted>" }
            if let key, isIdentifierKey(key) { return stableID(string) }
            return sanitizeScalar(string, key: key)
        }
        if let number = value as? NSNumber, let key {
            if isSensitiveKey(key) || isLocationKey(key) { return "<redacted>" }
            if isIdentifierKey(key) { return stableID(number.stringValue) }
        }
        return value
    }

    private static func sanitizeScalar(_ value: String, key: String?) -> String {
        if let key, isSensitiveKey(key) { return "<redacted>" }
        if let key, isIdentifierKey(key), !value.isEmpty { return stableID(value) }
        return sanitizePlainText(value)
    }

    static func sanitizePlainText(_ value: String) -> String {
        if value.hasPrefix("http://") || value.hasPrefix("https://"), let url = URL(string: value) {
            return sanitizedURL(url)
        }
        var output = value
        output = replace(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, in: output, with: "<redacted-email>")
        output = replace(#"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#, in: output, with: "<redacted-token>")
        output = replace(#"(?i)bearer\s+[A-Za-z0-9._~+/=-]+"#, in: output, with: "Bearer <redacted>")
        if output.count >= 80, !output.contains(" "), !output.contains("\n") {
            return "<redacted-long-token>"
        }
        return output
    }

    private static func sanitizeFormEncoded(_ body: String) -> String {
        body.split(separator: "&", omittingEmptySubsequences: false).map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let key = parts.first.map(String.init) ?? ""
            let value = parts.count > 1 ? String(parts[1]).removingPercentEncoding ?? String(parts[1]) : ""
            return "\(key)=\(sanitizeScalar(value, key: key))"
        }.joined(separator: "&")
    }

    private static func sanitizePathSegment(_ segment: String) -> String {
        if segment.isEmpty { return segment }
        if segment.contains("@") { return "<redacted-email>" }
        if isStableIdentifierShape(segment) { return stableID(segment) }
        return sanitizePlainText(segment)
    }

    private static func isSensitiveKey(_ key: String) -> Bool {
        let normalized = normalizedKey(key)
        if isLocationKey(key) || isSSIDKey(key) { return true }
        if normalized == "pin" || normalized == "mobile" || normalized == "salt" || normalized == "xamzcfpop" { return true }
        return [
            "password", "passwd", "token", "secret", "authorization", "cookie", "apikey",
            "username", "email", "serial", "hardwareid", "devicekey", "privatekey",
            "sessionkey", "accesskey", "refreshkey", "2facode", "mfacode", "smscode", "onetimecode", "verificationcode",
            "signature", "verifier", "srpa", "srpb", "phone", "firstname", "lastname", "fullname",
            "macaddress", "ipaddress", "devicegroupkey", "credential"
        ].contains { normalized.contains($0) }
    }

    private static func isSSIDKey(_ key: String) -> Bool {
        let lowercased = key.lowercased()
        return lowercased.hasSuffix("ssid")
    }

    private static func isLocationKey(_ key: String) -> Bool {
        let normalized = normalizedKey(key)
        if normalized == "lat" || normalized == "lng" || normalized == "lon" || normalized == "mac" || normalized == "ip" { return true }
        return [
            "latitude", "longitude", "address", "street", "city", "postcode", "postalcode", "zipcode", "location"
        ].contains { normalized.contains($0) }
    }

    private static func isIdentifierKey(_ key: String) -> Bool {
        let lowercased = key.lowercased()
        let normalized = normalizedKey(key)
        if normalized == "id" || normalized == "uuid" || lowercased.hasSuffix("_id") || lowercased.hasSuffix("-id") { return true }
        if key.hasSuffix("ID") || key.hasSuffix("Id") || normalized.contains("requestid") || normalized == "cfray" { return true }
        return ["deviceid", "nodeid", "zoneid", "dingid", "hardwareid", "productid", "userid", "ownerid", "parent", "clipid", "useridforsrp", "sub"].contains(normalized)
    }

    private static func normalizedKey(_ key: String) -> String {
        key.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
    }

    private static func isStableIdentifierShape(_ value: String) -> Bool {
        if value.count >= 6, value.allSatisfy(\.isNumber) { return true }
        return value.count >= 20 && value.allSatisfy { $0.isHexDigit || $0 == "-" }
    }

    private static func isIPAddressLiteral(_ host: String) -> Bool {
        if host.contains(":") { return true }
        let parts = host.split(separator: ".")
        return parts.count == 4 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    private static let pseudonymSalt = UUID().uuidString

    private static func stableID(_ value: String) -> String {
        let digest = Data(SHA256.hash(data: Data((pseudonymSalt + "\0" + value).utf8))).prefix(6).map { String(format: "%02x", $0) }.joined()
        return "id-\(digest)"
    }

    private static func canonicalJSON(_ value: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func replace(_ pattern: String, in value: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return value }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.stringByReplacingMatches(in: value, range: range, withTemplate: replacement)
    }
}
