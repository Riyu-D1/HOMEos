import Foundation

enum SensitiveTextSanitizer {
    static func sanitize(_ value: String) -> String {
        var output = redactKeyValueSecrets(in: value)
        output = replace(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, in: output, with: "<redacted-email>")
        output = replace(#"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#, in: output, with: "<redacted-token>")
        output = replace(#"(?i)bearer\s+[A-Za-z0-9._~+/=-]+"#, in: output, with: "Bearer <redacted>")
        if output.count >= 80, !output.contains(" "), !output.contains("\n") {
            return "<redacted-long-token>"
        }
        return output
    }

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

            let valueIsOpaque = isOpaqueSecretValueKey(value[keyRange])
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
                var index = contentStart
                while index < value.endIndex {
                    let character = value[index]
                    if character == "\n" || (!valueIsOpaque && (character == "}" || character == "]")) {
                        break
                    }
                    if !valueIsOpaque, (character == "," || character == "&") {
                        let afterDelimiter = value.index(after: index)
                        if delimiterIntroducesField(in: value, after: afterDelimiter) {
                            break
                        }
                    }
                    if character.isWhitespace {
                        let nextNonWhitespace = skipWhitespace(in: value, from: index)
                        if sensitiveAssignmentStarts(in: value, at: nextNonWhitespace, keyRegex: keyRegex) {
                            break
                        }
                    }
                    index = value.index(after: index)
                }
                contentEnd = index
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

    private static func sensitiveAssignmentStarts(in value: String, at start: String.Index, keyRegex: NSRegularExpression) -> Bool {
        guard start < value.endIndex else { return false }
        let range = NSRange(start..<value.endIndex, in: value)
        guard let match = keyRegex.firstMatch(in: value, options: [.anchored], range: range),
              let keyRange = Range(match.range, in: value),
              keyRange.lowerBound == start else { return false }
        return assignmentContentStart(in: value, afterKeyAt: keyRange.upperBound) != nil
    }

    private static func skipWhitespace(in value: String, from start: String.Index) -> String.Index {
        var index = start
        while index < value.endIndex, value[index].isWhitespace {
            index = value.index(after: index)
        }
        return index
    }

    private static func delimiterIntroducesField(in value: String, after start: String.Index) -> Bool {
        var index = skipWhitespace(in: value, from: start)
        guard index < value.endIndex else { return false }
        if isQuote(value[index]) {
            index = value.index(after: index)
        }
        let keyStart = index
        while index < value.endIndex {
            let character = value[index]
            guard character.isLetter || character.isNumber || character == "_" || character == "-" else { break }
            index = value.index(after: index)
        }
        guard index > keyStart else { return false }
        if index < value.endIndex, isQuote(value[index]) {
            index = value.index(after: index)
        }
        index = skipWhitespace(in: value, from: index)
        return index < value.endIndex && (value[index] == ":" || value[index] == "=")
    }

    private static func isOpaqueSecretValueKey(_ key: Substring) -> Bool {
        key.lowercased() == "cookie"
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
