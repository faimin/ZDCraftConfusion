import Foundation

public enum RefactorProtectionError: Error, Sendable, Equatable {
    case invalidSymbol, tooManySymbols
}

/// Explicit case-sensitive identifiers an AI candidate must not rename or remove.
/// Lexical occurrence guard over the whole text (comments/strings included),
/// not semantic proof: moving a name into a comment while renaming code is undetected.
public struct RefactorProtection: Sendable, Equatable {
    public static let maxSymbols = 256
    public static let maxSymbolBytes = 128
    public static let none = RefactorProtection(validated: [])

    /// Sorted, unique.
    public let symbols: [String]

    public init(symbols: [String]) throws {
        guard symbols.count <= Self.maxSymbols else { throw RefactorProtectionError.tooManySymbols }
        guard Set(symbols).count == symbols.count, symbols.allSatisfy(Self.isValid) else {
            throw RefactorProtectionError.invalidSymbol
        }
        self.init(validated: symbols.sorted())
    }

    private init(validated: [String]) { symbols = validated }

    /// Comma/whitespace separated list; empty text yields `.none`.
    public static func parse(_ text: String) throws -> RefactorProtection {
        guard text.utf8.count <= maxSymbols * (maxSymbolBytes + 2) else { throw RefactorProtectionError.tooManySymbols }
        let names = text.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
        return try RefactorProtection(symbols: names)
    }

    public var isEmpty: Bool { symbols.isEmpty }

    /// Legacy provenance is unchanged without protection; otherwise binds the exact list.
    public func templateVersion(base: String) -> String {
        guard !isEmpty else { return base }
        return base + "+protect-" + FileDigest.sha256(Data(symbols.joined(separator: "\n").utf8))
    }

    /// Listed names occurring as complete identifier tokens, sorted.
    public func present(in source: String) -> [String] {
        let counts = occurrences(in: source)
        return symbols.filter { counts[$0, default: 0] > 0 }
    }

    /// Names whose occurrence count decreased from original to candidate, sorted.
    public func lost(original: String, candidate: String) -> [String] {
        guard !isEmpty else { return [] }
        let before = occurrences(in: original), after = occurrences(in: candidate)
        return symbols.filter { after[$0, default: 0] < before[$0, default: 0] }
    }

    /// Prompt suffix naming only identifiers present in this file; nil when none apply.
    func promptSuffix(for source: String) -> String? {
        let names = present(in: source)
        guard !names.isEmpty else { return nil }
        return "\nProtected identifiers (keep every occurrence spelled exactly): " + names.joined(separator: ", ")
    }

    private func occurrences(in text: String) -> [String: Int] {
        guard !isEmpty else { return [:] }
        let wanted = Set(symbols)
        var counts: [String: Int] = [:]
        var token = String.UnicodeScalarView()
        func flush() {
            if !token.isEmpty {
                let word = String(token)
                if wanted.contains(word) { counts[word, default: 0] += 1 }
                token.removeAll(keepingCapacity: true)
            }
        }
        for scalar in text.unicodeScalars {
            if scalar == "_" || scalar == "$" || CharacterSet.alphanumerics.contains(scalar) {
                token.append(scalar)
            } else {
                flush()
            }
        }
        flush()
        return counts
    }

    private static func isValid(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard let first = bytes.first, bytes.count <= maxSymbolBytes,
              first == 95 || (65...90).contains(first) || (97...122).contains(first) else { return false }
        return bytes.allSatisfy { $0 == 95 || (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) }
    }
}
