import Foundation

/// defensive display-text redaction for user-facing component copy.
///
/// Backend errors are already expected to be redacted, but reusable UI must not
/// amplify a provider/backend mistake by echoing endpoint URLs, bearer tokens,
/// provider keys, email addresses, one-time codes or key/value secrets. Normal
/// error presentation uses fixed concise copy; this helper protects the small
/// amount of model/backend-originated summary text that is legitimately shown.
///
/// The functions are pure value transformations. They perform no logging and
/// never retain the input beyond the transformation itself.
enum SafeDisplayText {

    /// Returns secret-redacted text without truncating semantic content or
    /// rewriting interior whitespace. Use this for exact command/action rows:
    /// device and room names remain textually intact unless a secret-shaped
    /// fragment must be redacted for safety.
    static func redacted(_ value: String) -> String {
        var output = replace(#"\bhttps?://[^\s]+"#, in: value, with: "<redacted-url>")
        output = redactKeyValueSecrets(in: output)
        output = replace(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, in: output, with: "<redacted-email>")
        output = replace(#"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#, in: output, with: "<redacted-token>")
        output = replace(#"(?i)bearer\s+[A-Za-z0-9._~+/=-]+"#, in: output, with: "Bearer <redacted>")
        output = replace(#"(?i)\bsk(?:-ant)?-[A-Za-z0-9_-]{10,}\b"#, in: output, with: "<redacted-provider-key>")
        let normalized = normalizedWhitespace(output)
        if normalized.count >= 80, !normalized.contains(" ") {
            return "<redacted-long-token>"
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns concise single-line display copy. Truncation and whitespace
    /// normalization are reserved for non-exact status summaries only; exact
    /// proposed action rows must use `redacted(_:)` so no command value is hidden.
    static func concise(_ value: String, maximumLength: Int = 180) -> String {
        let cleaned = normalizedWhitespace(redacted(value))
        guard maximumLength > 1, cleaned.count > maximumLength else { return cleaned }
        let end = cleaned.index(cleaned.startIndex, offsetBy: maximumLength - 1)
        var prefix = String(cleaned[..<end])
        while let last = prefix.last, last.isWhitespace || last == "," || last == ";" || last == ":" {
            prefix.removeLast()
        }
        return prefix + "…"
    }

    private static func normalizedWhitespace(_ value: String) -> String {
        value
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .joined(separator: " ")
    }

    /// Redacts assignment values for security-sensitive keys. Quoted and
    /// structured values have deterministic ends; unquoted opaque secrets are
    /// conservatively redacted through the end of the string because any
    /// delimiter might itself be part of the secret.
    private static func redactKeyValueSecrets(in value: String) -> String {
        let keyPattern = #"(?i)\b(?:[a-z0-9_-]*(?:token|password|passwd|secret|key)|authorization|cookie|signature|verifier|srp[_-]?[ab]|salt|credential|username|hardware[_-]?id|(?:2fa|mfa|sms(?:[_-]?mfa)?|one[_-]?time|verification)[_-]?code)\b"#
        guard let keyRegex = try? NSRegularExpression(pattern: keyPattern) else { return value }
        let fullRange = NSRange(value.startIndex..<value.endIndex, in: value)
        let matches = keyRegex.matches(in: value, range: fullRange)
        guard !matches.isEmpty else { return value }

        var result = ""
        var cursor = value.startIndex
        for match in matches {
            guard let keyRange = Range(match.range, in: value), keyRange.lowerBound >= cursor else { continue }
            guard let contentStart = assignmentContentStart(in: value, afterKeyAt: keyRange.upperBound), contentStart < value.endIndex else { continue }

            let contentEnd: String.Index
            let replacement: String
            if let quote = quoteScalarValue(value[contentStart]) {
                var index = value.index(after: contentStart)
                while index < value.endIndex {
                    if value[index] == "\\" {
                        index = value.index(after: index)
                        if index < value.endIndex {
                            index = value.index(after: index)
                        }
                        continue
                    }
                    if scalarValue(value[index]) == quote {
                        index = value.index(after: index)
                        break
                    }
                    index = value.index(after: index)
                }
                contentEnd = index
                replacement = "\"<redacted>\""
            } else if closingDelimiterScalar(forOpening: value[contentStart]) != nil {
                contentEnd = structuredValueEnd(in: value, from: contentStart)
                replacement = "<redacted>"
            } else {
                contentEnd = value.endIndex
                replacement = "<redacted>"
            }

            result.append(contentsOf: value[cursor..<keyRange.lowerBound])
            result.append(contentsOf: value[keyRange.lowerBound..<contentStart])
            result.append(replacement)
            cursor = contentEnd
        }
        result.append(contentsOf: value[cursor..<value.endIndex])
        return result
    }

    private static func assignmentContentStart(in value: String, afterKeyAt start: String.Index) -> String.Index? {
        var index = start
        if index < value.endIndex, isQuote(value[index]) {
            index = value.index(after: index)
        }
        index = skipWhitespace(in: value, from: index)
        guard index < value.endIndex, value[index] == ":" || value[index] == "=" else { return nil }
        return skipWhitespace(in: value, from: value.index(after: index))
    }

    private static func skipWhitespace(in value: String, from start: String.Index) -> String.Index {
        var index = start
        while index < value.endIndex, value[index].isWhitespace {
            index = value.index(after: index)
        }
        return index
    }

    private static func structuredValueEnd(in value: String, from start: String.Index) -> String.Index {
        guard let firstClosing = closingDelimiterScalar(forOpening: value[start]) else { return start }
        var closingStack: [UInt32] = [firstClosing]
        var activeQuote: UInt32?
        var index = value.index(after: start)
        while index < value.endIndex {
            let character = value[index]
            if let quote = activeQuote {
                if character == "\\" {
                    index = value.index(after: index)
                    if index < value.endIndex {
                        index = value.index(after: index)
                    }
                    continue
                }
                if scalarValue(character) == quote {
                    activeQuote = nil
                }
                index = value.index(after: index)
                continue
            }
            if let quote = quoteScalarValue(character) {
                activeQuote = quote
                index = value.index(after: index)
                continue
            }
            if let closing = closingDelimiterScalar(forOpening: character) {
                closingStack.append(closing)
                index = value.index(after: index)
                continue
            }
            if scalarValue(character) == closingStack.last {
                closingStack.removeLast()
                index = value.index(after: index)
                if closingStack.isEmpty {
                    return index
                }
                continue
            }
            index = value.index(after: index)
        }
        return value.endIndex
    }

    private static func closingDelimiterScalar(forOpening character: Character) -> UInt32? {
        switch scalarValue(character) {
        case 123: return 125
        case 91: return 93
        default: return nil
        }
    }

    private static func scalarValue(_ character: Character) -> UInt32? {
        character.unicodeScalars.first?.value
    }

    private static func quoteScalarValue(_ character: Character) -> UInt32? {
        guard let scalar = scalarValue(character), scalar == 34 || scalar == 39 else { return nil }
        return scalar
    }

    private static func isQuote(_ character: Character) -> Bool {
        quoteScalarValue(character) != nil
    }

    private static func replace(_ pattern: String, in value: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return value }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.stringByReplacingMatches(in: value, range: range, withTemplate: replacement)
    }
}
