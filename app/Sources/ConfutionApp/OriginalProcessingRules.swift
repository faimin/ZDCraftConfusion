import Foundation

enum OriginalCommentProcessor {
    static func removeComments(_ content: String, preserveCopyright: Bool = false,
                               preserveLicense: Bool = false) -> String {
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
        while index < characters.count {
            let character = characters[index]
            if character == "\"" || character == "'" {
                let quote = character
                result.append(character)
                index += 1
                while index < characters.count {
                    let next = characters[index]
                    result.append(next)
                    index += 1
                    if next == "\\", index < characters.count {
                        result.append(characters[index])
                        index += 1
                    } else if next == quote {
                        break
                    }
                }
            } else if character == "/", index + 1 < characters.count,
                      characters[index + 1] == "/" {
                index += 2
                while index < characters.count && characters[index] != "\n" { index += 1 }
            } else if character == "/", index + 1 < characters.count,
                      characters[index + 1] == "*" {
                index += 2
                while index + 1 < characters.count &&
                    !(characters[index] == "*" && characters[index + 1] == "/") { index += 1 }
                index = min(index + 2, characters.count)
            } else {
                result.append(character)
                index += 1
            }
        }
        result = result.replacingOccurrences(of: #"\n\s*\n"#, with: "\n\n", options: .regularExpression)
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

    mutating func protect(_ content: String, filePath: String = "") -> String {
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
                anchor = "«U\(mappings.count + 1)»"
                mappings.append(Mapping(anchor: anchor, dataType: "url", originalValue: base,
                                        context: match.url, formatSuffix: suffix, filePath: filePath))
            }
            output.replaceCharacters(in: match.range, with: anchor + suffix)
        }
        return output as String
    }

    func restore(_ content: String) -> String {
        var output = content
        for mapping in mappings {
            output = output.replacingOccurrences(of: mapping.anchor, with: mapping.originalValue)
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
