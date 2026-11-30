import Foundation

public enum RefactorChunkingError: Error, Equatable { case invalidBudget }

/// Opt-in structure-bounded splitting of oversized AI refactoring inputs.
/// Files at or under the budget keep the exact single-request behavior. Oversized
/// Swift/Objective-C/Dart files are split only at lexically top-level line boundaries;
/// every other language, or any single top-level unit larger than the budget, is refused
/// before any part of that file is sent. The budget is UTF-8 bytes, not model tokens.
public struct RefactorChunking: Sendable, Equatable {
    public static let minimumBytes = 256
    public static let maximumBytes = 1_048_576
    public static let none = RefactorChunking(unchecked: nil)

    public let maxChunkBytes: Int?

    public init(maxChunkBytes: Int?) throws {
        if let maxChunkBytes {
            guard (Self.minimumBytes...Self.maximumBytes).contains(maxChunkBytes) else { throw RefactorChunkingError.invalidBudget }
        }
        self.maxChunkBytes = maxChunkBytes
    }

    private init(unchecked: Int?) { maxChunkBytes = unchecked }

    /// Parses an optional decimal byte budget; empty text means no chunking.
    public static func parse(_ text: String) throws -> RefactorChunking {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .none }
        guard trimmed.utf8.count <= 8, trimmed.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(trimmed) else {
            throw RefactorChunkingError.invalidBudget
        }
        return try RefactorChunking(maxChunkBytes: value)
    }

    public func templateVersion(base: String) -> String {
        guard let maxChunkBytes else { return base }
        return base + "+chunk-\(maxChunkBytes)-v1"
    }

    static let maxChunks = 4096

    static func prompt(part: Int, of count: Int) -> String {
        " This input is part \(part) of \(count) of one source file, split at top-level boundaries; return only the complete replacement for this part."
    }

    /// Ordered chunks whose concatenation is exactly `source`, each at most `maxChunkBytes`.
    static func plan(_ source: String, relativePath: String, maxChunkBytes: Int) throws -> [String] {
        guard source.utf8.count > maxChunkBytes else { return [source] }
        guard let segments = segments(source, relativePath: relativePath) else { throw RefactorFailureKind.chunkLimit }
        var chunks: [String] = []
        var current = ""
        var currentBytes = 0
        for segment in segments {
            let bytes = segment.utf8.count
            guard bytes <= maxChunkBytes else { throw RefactorFailureKind.chunkLimit }
            if currentBytes + bytes > maxChunkBytes {
                chunks.append(current)
                current = ""
                currentBytes = 0
            }
            current += segment
            currentBytes += bytes
        }
        if !current.isEmpty { chunks.append(current) }
        guard chunks.count <= maxChunks else { throw RefactorFailureKind.chunkLimit }
        return chunks
    }

    enum Language { case swift, objectiveC, dart }

    static func language(for relativePath: String) -> Language? {
        switch (relativePath as NSString).pathExtension.lowercased() {
        case "swift": .swift
        case "h", "m", "mm": .objectiveC
        case "dart": .dart
        default: nil
        }
    }

    /// Splits at line ends outside comments, strings and preprocessor conditionals where
    /// bracket depth is zero and the line is blank, closed a brace block, ends in `;`, or
    /// closes the outermost `#if`. Parenthesized attributes never create a boundary.
    /// Never splits immediately before an Objective-C `@end` line.
    static func segments(_ source: String, relativePath: String) -> [String]? {
        guard let language = language(for: relativePath) else { return nil }
        var scanner = BoundaryScanner(bytes: Array(source.utf8), language: language)
        let cuts = scanner.cuts()
        // A Swift `/` that may open a regex literal can hide brackets; refuse instead of guessing.
        guard !scanner.ambiguous else { return nil }
        var result: [String] = []
        var start = 0
        let bytes = scanner.bytes
        for cut in cuts + [bytes.count] where cut > start {
            result.append(String(decoding: bytes[start..<cut], as: UTF8.self))
            start = cut
        }
        return result
    }
}

private struct BoundaryScanner {
    let bytes: [UInt8]
    let language: RefactorChunking.Language
    var i = 0
    private(set) var ambiguous = false

    init(bytes: [UInt8], language: RefactorChunking.Language) { self.bytes = bytes; self.language = language }

    private func at(_ offset: Int) -> UInt8? { i + offset < bytes.count ? bytes[i + offset] : nil }
    private static func isIdentifier(_ byte: UInt8) -> Bool {
        byte >= 0x80 || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "$") ||
            (byte >= 0x30 && byte <= 0x39) || (byte | 0x20 >= 0x61 && byte | 0x20 <= 0x7A)
    }
    private func matches(_ text: String, at offset: Int) -> Bool {
        let pattern = Array(text.utf8)
        guard offset + pattern.count <= bytes.count else { return false }
        return Array(bytes[offset..<offset + pattern.count]) == pattern
    }

    mutating func cuts() -> [Int] {
        var cuts: [Int] = []
        var depth = 0, braces = 0, conditional = 0
        var lineStart = 0
        var lineBlank = true
        var lineTouchedDepth = false
        var lineClosedConditional = false
        var lastSignificant: UInt8?
        var lastContentEnd = 0
        while i < bytes.count {
            let c = bytes[i]
            if c == UInt8(ascii: "\n") {
                i += 1
                if depth == 0, conditional == 0,
                   lineBlank || lineTouchedDepth || lineClosedConditional || lastSignificant == UInt8(ascii: ";") {
                    cuts.append(i)
                }
                if !lineBlank { lastContentEnd = i }
                lineStart = i
                lineBlank = true
                lineTouchedDepth = braces > 0
                lineClosedConditional = false
                lastSignificant = nil
                continue
            }
            if c == UInt8(ascii: " ") || c == UInt8(ascii: "\t") || c == UInt8(ascii: "\r") { i += 1; continue }
            if skipComment() { lineBlank = false; continue }
            if lineBlank {
                lineBlank = false
                if language == .objectiveC, matches("@end", at: i) {
                    // Keep `@end` with the preceding content even across blank lines.
                    while let last = cuts.last, last >= lastContentEnd { cuts.removeLast() }
                }
                if c == UInt8(ascii: "#"), language != .dart, let directive = directive() {
                    switch directive {
                    case "if", "ifdef", "ifndef": conditional += 1
                    case "endif":
                        conditional = max(0, conditional - 1)
                        lineClosedConditional = conditional == 0
                    default: break
                    }
                    if language == .objectiveC { skipDirectiveLine(); continue }
                }
            }
            if skipString() { lastSignificant = UInt8(ascii: "\""); continue }
            noteSlash()
            switch c {
            case UInt8(ascii: "{"):
                depth += 1
                braces += 1
                lineTouchedDepth = true
            case UInt8(ascii: "("), UInt8(ascii: "["): depth += 1
            case UInt8(ascii: "}"):
                depth = max(0, depth - 1)
                braces = max(0, braces - 1)
            case UInt8(ascii: ")"), UInt8(ascii: "]"): depth = max(0, depth - 1)
            default: break
            }
            lastSignificant = c
            i += 1
        }
        return cuts
    }

    /// Swift: a `/` not followed by whitespace or `=` may start a regex literal (`/}/`, `#/…/#`).
    private mutating func noteSlash() {
        guard language == .swift, bytes[i] == UInt8(ascii: "/") else { return }
        if let next = at(1), [UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "="), UInt8(ascii: "\n"), UInt8(ascii: "\r")].contains(next) { return }
        if at(1) == nil { return }
        ambiguous = true
    }

    private func directive() -> String? {
        var j = i + 1
        if language == .objectiveC { while j < bytes.count, bytes[j] == UInt8(ascii: " ") || bytes[j] == UInt8(ascii: "\t") { j += 1 } }
        let start = j
        while j < bytes.count, Self.isIdentifier(bytes[j]) { j += 1 }
        return j > start ? String(decoding: bytes[start..<j], as: UTF8.self) : nil
    }

    /// C preprocessor lines (with backslash continuations) carry no structural brackets.
    private mutating func skipDirectiveLine() {
        while i < bytes.count {
            if bytes[i] == UInt8(ascii: "\\"), at(1) == UInt8(ascii: "\n") { i += 2; continue }
            if bytes[i] == UInt8(ascii: "\n") { return }
            if skipComment() { continue }
            i += 1
        }
    }

    /// Line comments stop before the newline; block comments nest in Swift and Dart.
    private mutating func skipComment() -> Bool {
        guard bytes[i] == UInt8(ascii: "/") else { return false }
        if at(1) == UInt8(ascii: "/") {
            while i < bytes.count, bytes[i] != UInt8(ascii: "\n") { i += 1 }
            return true
        }
        guard at(1) == UInt8(ascii: "*") else { return false }
        i += 2
        var nesting = 1
        while i < bytes.count, nesting > 0 {
            if bytes[i] == UInt8(ascii: "*"), at(1) == UInt8(ascii: "/") { nesting -= 1; i += 2; continue }
            if language != .objectiveC, bytes[i] == UInt8(ascii: "/"), at(1) == UInt8(ascii: "*") { nesting += 1; i += 2; continue }
            i += 1
        }
        return true
    }

    private mutating func skipString() -> Bool {
        let c = bytes[i]
        switch language {
        case .swift:
            var hashes = 0
            while at(hashes) == UInt8(ascii: "#") { hashes += 1 }
            guard at(hashes) == UInt8(ascii: "\"") else { return false }
            i += hashes
            skipSwiftString(hashes: hashes)
            return true
        case .objectiveC:
            if c == UInt8(ascii: "@"), at(1) == UInt8(ascii: "\"") { i += 1 }
            guard bytes[i] == UInt8(ascii: "\"") || bytes[i] == UInt8(ascii: "'") else { return false }
            skipSimpleQuoted(quote: bytes[i], escapes: true)
            return true
        case .dart:
            var raw = false
            if c == UInt8(ascii: "r"), let next = at(1), next == UInt8(ascii: "'") || next == UInt8(ascii: "\""),
               i == 0 || !Self.isIdentifier(bytes[i - 1]) {
                raw = true
                i += 1
            }
            let quote = bytes[i]
            guard quote == UInt8(ascii: "'") || quote == UInt8(ascii: "\"") else { return false }
            if at(1) == quote, at(2) == quote {
                i += 3
                skipDartBody(quote: quote, triple: true, raw: raw)
            } else {
                i += 1
                skipDartBody(quote: quote, triple: false, raw: raw)
            }
            return true
        }
    }

    private mutating func skipSimpleQuoted(quote: UInt8, escapes: Bool) {
        i += 1
        while i < bytes.count {
            let c = bytes[i]
            if escapes, c == UInt8(ascii: "\\") { i += 2; continue }
            if c == quote { i += 1; return }
            if c == UInt8(ascii: "\n") { return }
            i += 1
        }
    }

    private mutating func skipSwiftString(hashes: Int) {
        let multiline = at(1) == UInt8(ascii: "\"") && at(2) == UInt8(ascii: "\"")
        i += multiline ? 3 : 1
        while i < bytes.count {
            let c = bytes[i]
            if c == UInt8(ascii: "\\"), (0..<hashes).allSatisfy({ at(1 + $0) == UInt8(ascii: "#") }) {
                i += 1 + hashes
                if at(0) == UInt8(ascii: "(") { i += 1; skipCode(until: UInt8(ascii: ")")) } else { i += 1 }
                continue
            }
            if c == UInt8(ascii: "\"") {
                let closeLength = multiline ? 3 : 1
                if (0..<closeLength).allSatisfy({ at($0) == UInt8(ascii: "\"") }),
                   (0..<hashes).allSatisfy({ at(closeLength + $0) == UInt8(ascii: "#") }) {
                    i += closeLength + hashes
                    return
                }
            }
            if c == UInt8(ascii: "\n"), !multiline { return }
            i += 1
        }
    }

    private mutating func skipDartBody(quote: UInt8, triple: Bool, raw: Bool) {
        while i < bytes.count {
            let c = bytes[i]
            if !raw, c == UInt8(ascii: "\\") { i += 2; continue }
            if !raw, c == UInt8(ascii: "$"), at(1) == UInt8(ascii: "{") { i += 2; skipCode(until: UInt8(ascii: "}")); continue }
            if c == quote, !triple || (at(1) == quote && at(2) == quote) { i += triple ? 3 : 1; return }
            if c == UInt8(ascii: "\n"), !triple { return }
            i += 1
        }
    }

    /// Interpolated expression: balanced brackets with nested comments and strings.
    private mutating func skipCode(until closer: UInt8) {
        var nesting = 0
        while i < bytes.count {
            if skipComment() || skipString() { continue }
            noteSlash()
            let c = bytes[i]
            i += 1
            switch c {
            case UInt8(ascii: "{"), UInt8(ascii: "("), UInt8(ascii: "["): nesting += 1
            case UInt8(ascii: "}"), UInt8(ascii: ")"), UInt8(ascii: "]"):
                if nesting == 0, c == closer { return }
                nesting = max(0, nesting - 1)
            default: break
            }
        }
    }
}
