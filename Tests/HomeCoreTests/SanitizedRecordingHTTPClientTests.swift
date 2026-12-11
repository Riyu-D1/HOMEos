import Foundation
import Testing
@testable import HomeCore

actor CaptureStubHTTPClient: HTTPClient {
    var response: HTTPResponse

    init(response: HTTPResponse) {
        self.response = response
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        response
    }

}

struct SanitizedRecordingHTTPClientTests {
    @Test func sanitizerRedactsSecretsIdentifiersLocationsAndBinaryMedia() throws {
        let json = """
        {
          "username": "real.user@example.com",
          "password": "secret-password",
          "access_token": "raw-access-token",
          "deviceID": "123456789",
          "dingID": 987654321,
          "latitude": 51.501,
          "SMS_MFA_CODE": "123456",
          "pin": "4321",
          "mobile": "+447700900123",
          "parent": "hive-parent-raw-id",
          "USER_ID_FOR_SRP": "f205e4d4-5061-7087-8465-13a120c2661a",
          "is_sidewalk_gateway": false,
          "nested": {
            "serialNumber": "real-serial",
            "safeValue": "visible",
            "valid": true,
            "url": "https://media.example.com/recordings/123456789?X-Amz-Signature=raw-signature&X-Amz-Credential=raw-credential"
          }
        }
        """
        let sanitized = try #require(HTTPCaptureSanitizer.sanitizedBody(Data(json.utf8), contentType: "application/json"))

        #expect(!sanitized.contains("real.user@example.com"))
        #expect(!sanitized.contains("secret-password"))
        #expect(!sanitized.contains("raw-access-token"))
        #expect(!sanitized.contains("123456789"))
        #expect(!sanitized.contains("987654321"))
        #expect(!sanitized.contains("51.501"))
        #expect(!sanitized.contains("123456"))
        #expect(!sanitized.contains("4321"))
        #expect(!sanitized.contains("+447700900123"))
        #expect(!sanitized.contains("hive-parent-raw-id"))
        #expect(!sanitized.contains("f205e4d4-5061-7087-8465-13a120c2661a"))
        #expect(!sanitized.contains("beed944527a9eb7fec3432e45253ef0b"))
        #expect(sanitized.contains("false"))
        #expect(!sanitized.contains("real-serial"))
        #expect(!sanitized.contains("raw-signature"))
        #expect(!sanitized.contains("raw-credential"))
        #expect(sanitized.contains("visible"))
        #expect(sanitized.contains("true"))
        #expect(sanitized.contains("id-"))

        let headers = HTTPCaptureSanitizer.sanitizedHeaders([
            "Authorization": "Bearer raw-token",
            "hardware_id": "hardware-secret",
            "Cookie": "session=secret",
            "x-amzn-requestid": "262082ea-9459-4a14-8009-8ddf86c8dfc5",
            "cf-ray": "a68512cc2dd8b84b-PDX",
            "x-amz-cf-pop": "HIO52-P1",
            "Accept": "application/json"
        ])
        #expect(headers["Authorization"] == "<redacted>")
        #expect(headers["hardware_id"] == "<redacted>")
        #expect(headers["Cookie"] == "<redacted>")
        #expect(headers["x-amzn-requestid"]?.hasPrefix("id-") == true)
        #expect(headers["x-amzn-requestid"]?.contains("262082ea") == false)
        #expect(headers["cf-ray"]?.hasPrefix("id-") == true)
        #expect(headers["cf-ray"]?.contains("PDX") == false)
        #expect(headers["x-amz-cf-pop"] == "<redacted>")
        #expect(headers["Accept"] == "application/json")

        let url = try #require(URL(string: "http://user:password@192.168.1.20/app/devices/123456789/history?token=raw-token&limit=10#fragment-token"))
        let sanitizedURL = HTTPCaptureSanitizer.sanitizedURL(url)
        #expect(!sanitizedURL.contains("192.168.1.20"))
        #expect(!sanitizedURL.contains("raw-token"))
        #expect(!sanitizedURL.contains("user:password"))
        #expect(!sanitizedURL.contains("fragment-token"))
        #expect(!sanitizedURL.contains("123456789"))
        #expect(sanitizedURL.contains("redacted-ip"))
        #expect(sanitizedURL.contains("limit=10"))

        let binary = HTTPCaptureSanitizer.sanitizedBody(Data([0xFF, 0xD8, 0xFF]), contentType: "image/jpeg")
        #expect(binary == "<binary 3 bytes omitted>")
    }

    @Test func sensitiveTextSanitizerRedactsKeyValueSecretsAndBearerTokens() {
        let input = #"Ring request failed: {"access_token":"raw-access-token","device_password":"device's secret with spaces"}"#
        let sanitized = SensitiveTextSanitizer.sanitize(input)

        #expect(!sanitized.contains("raw-access-token"))
        #expect(!sanitized.contains("device's secret with spaces"))
        #expect(!sanitized.contains("secret with spaces"))
        #expect(sanitized.contains(#""access_token":"<redacted>""#))
        #expect(sanitized.contains(#""device_password":"<redacted>""#))

        let unquoted = SensitiveTextSanitizer.sanitize("username=real.user@example.com hardware_id=hardware-secret SMS_MFA_CODE=123456 authorization: Bearer raw-auth-token, cookie: session=raw-session; other=raw-cookie")
        #expect(unquoted == "username=<redacted>")
        #expect(!unquoted.contains("real.user@example.com"))
        #expect(!unquoted.contains("hardware-secret"))
        #expect(!unquoted.contains("123456"))
        #expect(!unquoted.contains("raw-auth-token"))
        #expect(!unquoted.contains("raw-session"))
        #expect(!unquoted.contains("raw-cookie"))

        let bearer = SensitiveTextSanitizer.sanitize("Bearer raw-bearer-token")
        #expect(bearer == "Bearer <redacted>")

        let truncated = SensitiveTextSanitizer.sanitize(#"{"refresh_token":"raw-truncated-token"#)
        #expect(!truncated.contains("raw-truncated-token"))
        #expect(truncated.contains(#""refresh_token":"<redacted>""#))
    }

    @Test func sensitiveTextSanitizerRedactsStructuredCookiesAndUnicodeQuotedSecrets() {
        let cookie = SensitiveTextSanitizer.sanitize("cookie: session=abc&sig=raw-cookie-signature")
        #expect(cookie.contains("cookie: <redacted>"))
        #expect(!cookie.contains("raw-cookie-signature"))

        let nested = SensitiveTextSanitizer.sanitize(#"error {"credential":{"password":"nested,secret"}} trailing"#)
        #expect(nested.contains(#""credential":<redacted>"#))
        #expect(!nested.contains("nested,secret"))
        #expect(!nested.contains("secret"))

        let combining = SensitiveTextSanitizer.sanitize("{\"password\":\"\u{301}combined,secret\"}")
        #expect(combining.contains(#""password":"<redacted>""#))
        #expect(!combining.contains("combined"))
        #expect(!combining.contains("secret"))

        let unquotedJSON = SensitiveTextSanitizer.sanitize(#"error {"access_token":abc123,"error_description":"bad credentials"}"#)
        #expect(!unquotedJSON.contains("abc123"))
        #expect(unquotedJSON == #"error {"access_token":<redacted>"#)

        let commaPassword = SensitiveTextSanitizer.sanitize("password=abc,def username=real.user@example.com")
        #expect(commaPassword == "password=<redacted>")
        #expect(!commaPassword.contains("abc,def"))
        #expect(!commaPassword.contains("def"))
        #expect(!commaPassword.contains("real.user@example.com"))
    }

    @Test func recorderWritesSanitizedJSONLWithoutRawCredentials() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("homeos-capture-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let responseBody = Data("""
        {"access_token":"raw-access-token","owner":{"email":"real.user@example.com"},"deviceID":"123456789"}
        """.utf8)
        let stub = CaptureStubHTTPClient(response: HTTPResponse(statusCode: 200, headers: ["content-type": "application/json"], body: responseBody))
        let client = try SanitizedRecordingHTTPClient(wrapping: stub, directoryURL: directory)
        let request = HTTPRequest(
            url: try #require(URL(string: "https://example.test/oauth/token")),
            method: .post,
            headers: ["authorization": "Bearer raw-token", "content-type": "application/x-www-form-urlencoded"],
            body: Data("username=real.user%40example.com&password=secret-password".utf8)
        )

        _ = try await client.send(request)

        let capture = try String(contentsOf: directory.appendingPathComponent("http-capture.jsonl"), encoding: .utf8)
        #expect(capture.split(separator: "\n").count == 1)
        #expect(capture.contains("\"method\":\"POST\""))
        #expect(capture.contains("\"statusCode\":200"))
        #expect(!capture.contains("real.user@example.com"))
        #expect(!capture.contains("real.user%40example.com"))
        #expect(!capture.contains("secret-password"))
        #expect(!capture.contains("raw-access-token"))
        #expect(!capture.contains("raw-token"))
        #expect(!capture.contains("123456789"))
        #expect(capture.contains("<redacted>"))
    }

    @Test func recorderRejectsSymlinkedCaptureFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("homeos-capture-link-test-\(UUID().uuidString)", isDirectory: true)
        let directory = root.appendingPathComponent("captures", isDirectory: true)
        let outside = root.appendingPathComponent("outside.jsonl")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: outside)
        try FileManager.default.createSymbolicLink(atPath: directory.appendingPathComponent("http-capture.jsonl").path, withDestinationPath: outside.path)

        #expect(throws: (any Error).self) {
            try SanitizedRecordingHTTPClient(directoryURL: directory)
        }
    }

}
