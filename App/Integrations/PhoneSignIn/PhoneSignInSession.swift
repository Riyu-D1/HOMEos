import Foundation
import Security

/// One phone sign-in attempt: a random single-use URL token that expires
/// after five minutes. Requests without the exact token are answered as
/// "not found" so the listener reveals nothing about itself.
struct PhoneSignInSession {
    static let lifetime: TimeInterval = 5 * 60

    enum Route: Equatable {
        case form
        case submitCredentials
        case submitCode
    }

    enum Decision: Equatable {
        case allowed(Route)
        case notFound
        case expired
        case alreadyUsed
    }

    let token: String
    let expiresAt: Date
    private(set) var credentialsSubmitted = false
    private(set) var awaitingCode = false
    private(set) var isClosed = false

    init(now: Date = Date(), lifetime: TimeInterval = PhoneSignInSession.lifetime, token: String = PhoneSignInSession.randomToken()) {
        self.token = token
        self.expiresAt = now.addingTimeInterval(lifetime)
    }

    /// 32 random bytes, base64url without padding (43 characters).
    static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            preconditionFailure("SecRandomCopyBytes failed")
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    func isExpired(at now: Date) -> Bool { now >= expiresAt }

    /// Decides whether a request may proceed and records single-use state.
    mutating func authorize(method: String, path: String, now: Date) -> Decision {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let first = parts.first, Self.constantTimeEqual(first, token) else { return .notFound }
        guard !isClosed else { return .alreadyUsed }
        guard !isExpired(at: now) else {
            isClosed = true
            return .expired
        }
        switch (method, Array(parts.dropFirst())) {
        case ("GET", []):
            return .allowed(.form)
        case ("POST", ["signin"]):
            guard !credentialsSubmitted else { return .alreadyUsed }
            credentialsSubmitted = true
            return .allowed(.submitCredentials)
        case ("POST", ["code"]):
            guard awaitingCode else { return .alreadyUsed }
            awaitingCode = false
            return .allowed(.submitCode)
        default:
            return .notFound
        }
    }

    mutating func markAwaitingCode() { awaitingCode = true }
    mutating func close() { isClosed = true }

    private static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8), b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// Minimal HTTP/1.1 request parsing for the phone page. Bodies are
/// `application/x-www-form-urlencoded` and capped at 16 KB.
struct PhoneSignInHTTPRequest: Equatable {
    static let maximumSize = 16 * 1024

    let method: String
    let path: String
    let form: [String: String]

    /// Returns nil while more bytes are needed; throws on malformed or oversized input.
    static func parse(_ data: Data) throws -> PhoneSignInHTTPRequest? {
        guard data.count <= maximumSize else { throw PhoneSignInHTTPError.tooLarge }
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let head = String(data: data[..<headerEnd.lowerBound], encoding: .utf8) else { throw PhoneSignInHTTPError.malformed }
        let lines = head.components(separatedBy: "\r\n")
        let requestLine = lines[0].split(separator: " ")
        guard requestLine.count == 3 else { throw PhoneSignInHTTPError.malformed }
        var contentLength = 0
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1)
            if pair.count == 2, pair[0].lowercased() == "content-length" {
                guard let length = Int(pair[1].trimmingCharacters(in: .whitespaces)), length >= 0, length <= maximumSize else {
                    throw PhoneSignInHTTPError.malformed
                }
                contentLength = length
            }
        }
        let body = data[headerEnd.upperBound...]
        guard body.count >= contentLength else { return nil }
        let path = String(requestLine[1]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
        return PhoneSignInHTTPRequest(
            method: String(requestLine[0]),
            path: path,
            form: formFields(String(decoding: body.prefix(contentLength), as: UTF8.self))
        )
    }

    static func formFields(_ body: String) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map {
                String($0).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
            }
            if let key = parts.first, !key.isEmpty {
                fields[key] = parts.count > 1 ? parts[1] : ""
            }
        }
        return fields
    }
}

enum PhoneSignInHTTPError: Error {
    case malformed
    case tooLarge
}

/// The static pages served to the phone. No scripts, no external resources.
enum PhoneSignInPage {
    static func response(status: Int, title: String, body: String) -> Data {
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(escape(title))</title>
        <style>body{font:17px -apple-system,sans-serif;max-width:420px;margin:32px auto;padding:0 20px}input,button{font:inherit;width:100%;box-sizing:border-box;padding:12px;margin:6px 0 14px;border-radius:10px;border:1px solid #bbb}button{background:#111;color:#fff;border:0}</style>
        </head><body><h1>\(escape(title))</h1>\(body)</body></html>
        """
        let reason = [200: "OK", 400: "Bad Request", 404: "Not Found", 410: "Gone"][status] ?? "OK"
        let bytes = Data(html.utf8)
        let headers = [
            "HTTP/1.1 \(status) \(reason)",
            "Content-Type: text/html; charset=utf-8",
            "Content-Length: \(bytes.count)",
            "Cache-Control: no-store",
            "Referrer-Policy: no-referrer",
            "X-Content-Type-Options: nosniff",
            "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; form-action 'self'",
            "Connection: close",
            "", ""
        ].joined(separator: "\r\n")
        return Data(headers.utf8) + bytes
    }

    static func credentialsForm(token: String, integrationName: String) -> Data {
        response(status: 200, title: "Sign in to \(integrationName)", body: """
        <p>Your details go straight to the iPad on this Wi-Fi network and from there only to \(escape(integrationName)).</p>
        <form method="post" action="/\(token)/signin">
        <label>Email<input name="email" type="email" autocomplete="username" required></label>
        <label>Password<input name="password" type="password" autocomplete="current-password" required></label>
        <button type="submit">Sign in</button></form>
        """)
    }

    static func codeForm(token: String, prompt: String) -> Data {
        response(status: 200, title: "Verification code", body: """
        <p>\(escape(prompt))</p>
        <form method="post" action="/\(token)/code">
        <label>Code<input name="code" inputmode="numeric" autocomplete="one-time-code" required></label>
        <button type="submit">Verify</button></form>
        """)
    }

    static func message(status: Int = 200, title: String, text: String) -> Data {
        response(status: status, title: title, body: "<p>\(escape(text))</p>")
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
