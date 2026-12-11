import Foundation

enum SensitiveTextSanitizer {
    static func sanitize(_ value: String) -> String {
        var output = value
        let sensitiveKey = #"(?:[a-z0-9_-]*(?:token|password|passwd|secret|key)|authorization|cookie|signature|verifier|srp[_-]?[ab]|salt|credential|username|hardware[_-]?id|(?:2fa|mfa|sms|one[_-]?time|verification)[_-]?code)"#
        output = replace(
            #"(?i)\b("# + sensitiveKey + #")\b(["']?\s*[:=]\s*)(["'])([^"']*)\3"#,
            in: output,
            with: "$1$2$3<redacted>$3"
        )
        output = replace(
            #"(?i)\b(authorization|cookie)\b(["']?\s*[:=]\s*)([^\n,}\]"']+)"#,
            in: output,
            with: "$1$2<redacted>"
        )
        output = replace(
            #"(?i)\b("# + sensitiveKey + #")\b(["']?\s*[:=]\s*)([^\s,&}\]"']+)"#,
            in: output,
            with: "$1$2<redacted>"
        )
        output = replace(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, in: output, with: "<redacted-email>")
        output = replace(#"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#, in: output, with: "<redacted-token>")
        output = replace(#"(?i)bearer\s+[A-Za-z0-9._~+/=-]+"#, in: output, with: "Bearer <redacted>")
        if output.count >= 80, !output.contains(" "), !output.contains("\n") {
            return "<redacted-long-token>"
        }
        return output
    }

    private static func replace(_ pattern: String, in value: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return value }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.stringByReplacingMatches(in: value, range: range, withTemplate: replacement)
    }
}
