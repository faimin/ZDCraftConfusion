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
    public static let none = RefactorProtection(validated: [], detects: false)

    /// Sorted, unique.
    public let symbols: [String]
    /// Opt-in lexical over-approximation of runtime/IB/public names per Swift or Objective-C file.
    public let detectsDynamicSurfaces: Bool

    public init(symbols: [String], detectsDynamicSurfaces: Bool = false) throws {
        guard symbols.count <= Self.maxSymbols else { throw RefactorProtectionError.tooManySymbols }
        guard Set(symbols).count == symbols.count, symbols.allSatisfy(Self.isValid) else {
            throw RefactorProtectionError.invalidSymbol
        }
        self.init(validated: symbols.sorted(), detects: detectsDynamicSurfaces)
    }

    private init(validated: [String], detects: Bool) {
        symbols = validated
        detectsDynamicSurfaces = detects
    }

    /// Comma/whitespace separated list; empty text yields `.none`.
    public static func parse(_ text: String, detectsDynamicSurfaces: Bool = false) throws -> RefactorProtection {
        guard text.utf8.count <= maxSymbols * (maxSymbolBytes + 2) else { throw RefactorProtectionError.tooManySymbols }
        let names = text.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
        return try RefactorProtection(symbols: names, detectsDynamicSurfaces: detectsDynamicSurfaces)
    }

    public var isEmpty: Bool { symbols.isEmpty && !detectsDynamicSurfaces }

    /// Legacy provenance is unchanged without protection; otherwise binds the exact list and detection mode.
    public func templateVersion(base: String) -> String {
        var version = base
        if !symbols.isEmpty { version += "+protect-" + FileDigest.sha256(Data(symbols.joined(separator: "\n").utf8)) }
        if detectsDynamicSurfaces { version += "+surfaces-v1" }
        return version
    }

    /// Lexically detected names for a Swift/Objective-C file; empty for other languages.
    public static func detectedSurfaces(in source: String, relativePath: String) -> [String] {
        DynamicSurfaceDetector.detect(in: source, relativePath: relativePath)
    }

    /// Explicit names present in this file plus, when enabled, names detected from it. Sorted.
    public func protectedNames(in source: String, relativePath: String) -> [String] {
        var names = Set(present(in: source))
        if detectsDynamicSurfaces { names.formUnion(Self.detectedSurfaces(in: source, relativePath: relativePath)) }
        return names.sorted()
    }

    /// Listed names occurring as complete identifier tokens, sorted.
    public func present(in source: String) -> [String] {
        let counts = occurrences(in: source)
        return symbols.filter { counts[$0, default: 0] > 0 }
    }

    /// Explicit names whose occurrence count decreased from original to candidate, sorted.
    public func lost(original: String, candidate: String) -> [String] {
        Self.lost(names: symbols, original: original, candidate: candidate)
    }

    /// Names whose occurrence count decreased from original to candidate, sorted.
    public static func lost(names: [String], original: String, candidate: String) -> [String] {
        guard !names.isEmpty else { return [] }
        let before = occurrences(of: names, in: original), after = occurrences(of: names, in: candidate)
        return names.sorted().filter { after[$0, default: 0] < before[$0, default: 0] }
    }

    /// Prompt suffix for exactly these names; nil when none apply.
    static func promptSuffix(names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        return "\nProtected identifiers (keep every occurrence spelled exactly): " + names.joined(separator: ", ")
    }

    private func occurrences(in text: String) -> [String: Int] { Self.occurrences(of: symbols, in: text) }

    private static func occurrences(of names: [String], in text: String) -> [String: Int] {
        guard !names.isEmpty else { return [:] }
        let wanted = Set(names)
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
            if DynamicSurfaceDetector.isIdentifierScalar(scalar) {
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
