import Foundation

enum OriginalCommentProcessor {
    static func removeComments(_ content: String, preserveCopyright: Bool = false,
                               preserveLicense: Bool = false, nestedBlockComments: Bool = true) -> String {
        var header = ""
        if preserveCopyright || preserveLicense,
           let match = content.range(of: #"^\s*/\*[\s\S]*?\*/"#, options: .regularExpression) {
            let candidate = String(content[match])
            let lower = candidate.lowercased()
            if (preserveCopyright && (lower.contains("copyright") || candidate.contains("©"))) ||
                (preserveLicense && (lower.contains("license") || lower.contains("mit"))) {
                header = candidate
            }
        }
        let characters = Array(content)
        var index = 0
        var result = ""
        func matches(_ literal: String, at offset: Int) -> Bool {
            let expected = Array(literal)
            return offset + expected.count <= characters.count &&
                characters[offset..<(offset + expected.count)].elementsEqual(expected)
        }
        while index < characters.count {
            // Swift raw strings use matching hash counts; multiline strings
            // close only at the matching triple quote, not an interior quote.
            var quoteStart = index
            while quoteStart < characters.count && characters[quoteStart] == "#" { quoteStart += 1 }
            if quoteStart < characters.count,
               characters[quoteStart] == "\"" || (quoteStart == index && characters[quoteStart] == "'") {
                let hashCount = quoteStart - index
                let quote = characters[quoteStart]
                let delimiter = quote == "\"" && matches("\"\"\"", at: quoteStart) ? "\"\"\"" : String(quote)
                let closing = delimiter + String(repeating: "#", count: hashCount)
                let start = index
                index = quoteStart + delimiter.count
                while index < characters.count {
                    if matches(closing, at: index) { index += closing.count; break }
                    let escape = "\\" + String(repeating: "#", count: hashCount)
                    if matches(escape, at: index) {
                        index = min(index + escape.count + 1, characters.count)
                    } else { index += 1 }
                }
                result.append(contentsOf: characters[start..<index])
            } else if matches("//", at: index) {
                index += 2
                while index < characters.count && !characters[index].isNewline { index += 1 }
            } else if matches("/*", at: index) {
                index += 2
                var depth = 1
                var newlines = ""
                while index < characters.count && depth > 0 {
                    if nestedBlockComments && matches("/*", at: index) { depth += 1; index += 2 }
                    else if matches("*/", at: index) { depth -= 1; index += 2 }
                    else {
                        if characters[index].isNewline { newlines.append(characters[index]) }
                        index += 1
                    }
                }
                if !newlines.isEmpty { result += newlines }
                else if let previous = result.last, !previous.isWhitespace,
                        index < characters.count, !characters[index].isWhitespace {
                    result.append(" ")
                }
            } else {
                result.append(characters[index])
                index += 1
            }
        }
        if !header.isEmpty {
            result = header + "\n\n" + String(result.drop(while: { $0.isWhitespace }))
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct OriginalSensitiveDataProcessor: Sendable {
    struct Mapping: Codable, Sendable {
        let anchor: String
        let dataType: String
        let originalValue: String
        let context: String
        let formatSuffix: String
        let filePath: String
    }

    private(set) var mappings: [Mapping] = []

    // Original constant table: processors.sensitive_data_processor, 19 schemes.
    private static let schemes = "https|http|ftp|ftps|goto|app|deeplink|universal|file|data|blob|tel|mailto|sms|itms|itms-apps|itms-appss|market|intent"
    private static let formatPlaceholders = #"%[@diouxXeEfFgGaAcspnld%]|%\d*[diouxXeEfFgGaAcspnld]|\\\([^)]+\)|\{[^}]+\}"#

    private struct URLMatch {
        let range: NSRange
        let url: String
        let isFormat: Bool
    }

    mutating func protect(_ originalContent: String, filePath: String = "") -> String {
        var content = originalContent
        // A processor may be reused for several source files. Escape literal
        // occurrences of anchors from earlier files before protecting new URLs.
        for mapping in mappings where content.contains(mapping.anchor) {
            let anchor = freshAnchor(excluding: originalContent)
            content = content.replacingOccurrences(of: mapping.anchor, with: anchor)
            mappings.append(Mapping(anchor: anchor, dataType: "literal", originalValue: mapping.anchor,
                                    context: "", formatSuffix: "", filePath: filePath))
        }
        let scheme = Self.schemes
        let patterns: [(String, Bool)] = [
            (#"\[NSString\s+stringWithFormat:\s*@"(([^\"]*?)("# + scheme + #")://[^"]*)""#, true),
            (#"String\s*\(\s*format:\s*"(([^\"]*?)("# + scheme + #")://[^"]*)""#, true),
            (#""(([^\"]*?)("# + scheme + #")://[^"]*\\\([^)]+\)[^"]*)""#, true),
            (#"@"(("# + scheme + #")://[^"]+)""#, false),
            (#""(("# + scheme + #")://[^"]+)""#, false),
            (#"'(("# + scheme + #")://[^']+)'"#, false),
            (#"URL\s*\(\s*string:\s*"(("# + scheme + #")://[^"]+)""#, false)
        ]
        let source = content as NSString
        var positions = Set<String>()
        var matches: [URLMatch] = []
        for (pattern, isFormat) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            for match in regex.matches(in: content, range: NSRange(location: 0, length: source.length)) {
                let range = match.range(at: 1)
                let position = "\(range.location):\(range.length)"
                guard positions.insert(position).inserted else { continue }
                matches.append(URLMatch(range: range, url: source.substring(with: range), isFormat: isFormat))
            }
        }
        let output = NSMutableString(string: content)
        for match in matches.sorted(by: { $0.range.location > $1.range.location }) {
            let (base, suffix) = match.isFormat ? Self.splitURLAndFormat(match.url) : (match.url, "")
            let anchor: String
            if let existing = mappings.first(where: { $0.dataType == "url" && $0.originalValue == base }) {
                anchor = existing.anchor
            } else {
                anchor = freshAnchor(excluding: originalContent)
                mappings.append(Mapping(anchor: anchor, dataType: "url", originalValue: base,
                                        context: match.url, formatSuffix: suffix, filePath: filePath))
            }
            output.replaceCharacters(in: match.range, with: anchor + suffix)
        }
        return output as String
    }

    private func freshAnchor(excluding content: String) -> String {
        var number = mappings.count + 1
        while true {
            let anchor = "«U\(number)»"
            if !content.contains(anchor), !mappings.contains(where: {
                $0.anchor == anchor || $0.originalValue.contains(anchor)
            }) { return anchor }
            number += 1
        }
    }

    func restore(_ content: String) -> String {
        guard !mappings.isEmpty else { return content }
        let byAnchor = Dictionary(uniqueKeysWithValues: mappings.map { ($0.anchor, $0.originalValue) })
        let regex = try! NSRegularExpression(pattern: mappings.map { NSRegularExpression.escapedPattern(for: $0.anchor) }.joined(separator: "|"))
        var output = content
        // Match the original protected text once. Replacement values may contain
        // literal anchors, which must never be interpreted a second time.
        for match in regex.matches(in: content, range: NSRange(content.startIndex..., in: content)).reversed() {
            if let source = Range(match.range, in: content), let target = Range(match.range, in: output),
               let value = byAnchor[String(content[source])] { output.replaceSubrange(target, with: value) }
        }
        return output
    }

    private static func splitURLAndFormat(_ url: String) -> (String, String) {
        guard let match = url.range(of: formatPlaceholders, options: .regularExpression) else { return (url, "") }
        let prefix = url[..<match.lowerBound]
        let boundary = prefix.lastIndex(where: { "/?&=".contains($0) })
        let split = boundary.map { url.index(after: $0) } ?? match.lowerBound
        return (String(url[..<split]), String(url[split...]))
    }
}
