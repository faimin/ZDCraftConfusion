import Foundation

public enum SwiftInjectionError: Error, Sendable {
    case unsupportedInput, alreadyInjected, invalidSyntax
}

/// File-scope append only. No calls, imports, stored properties, or initializers are added.
/// Compiler parsing validates the boundary, not whole-project behavior or symbol resolution.
public actor SwiftInjection {
    private let validator = SwiftSyntaxValidator()
    private static let prefix = "__ConfutionInjected_"
    private static let providerID = UUID(uuidString: "C15321A8-557E-46DE-A7CB-70C59A9239B8")!

    public init() {}

    public func generate(snapshot: ProjectSnapshot, path: String, seed: UInt64, complexity: Int) async throws -> RefactorCandidate {
        guard let entry = snapshot.files.first(where: { $0.relativePath == path }) else { throw SwiftInjectionError.unsupportedInput }
        let file = try ChangeValidator.file(root: snapshot.root, relativePath: path)
        let source = try StegoResourceLoader.readRegularFile(from: file, maxBytes: 1_000_000)
        guard FileDigest.sha256(source) == entry.sha256 else { throw ChangeError.conflict(path) }
        return try await generate(source: source, relativePath: path, seed: seed, complexity: complexity)
    }

    public func generate(source: Data, relativePath: String, seed: UInt64, complexity: Int) async throws -> RefactorCandidate {
        try Task.checkCancellation()
        guard source.count <= 1_000_000, (1...16).contains(complexity),
              relativePath.hasSuffix(".swift"), !relativePath.hasPrefix("/"),
              !relativePath.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
              let text = String(data: source, encoding: .utf8), !text.contains("\0") else {
            throw SwiftInjectionError.unsupportedInput
        }
        guard !text.contains(Self.prefix) else { throw SwiftInjectionError.alreadyInjected }
        let hash = FileDigest.sha256(source)
        let provenance = CandidateProvenance(providerID: Self.providerID, modelID: "local-swift-injection",
            templateVersion: "append-v1:seed=\(seed):complexity=\(complexity)")
        // Construct directly: unlike model output, source may legitimately contain Markdown fences.
        let original = RefactorCandidate(replacement: .init(relativePath: relativePath,
            expectedOriginalSHA256: hash, replacement: source), provenance: provenance)
        guard try await validator.validate(original).status == .passed else { throw SwiftInjectionError.invalidSyntax }
        let identity = FileDigest.sha256(Data("\(seed):\(relativePath):\(hash)".utf8))
        var suffix = "\n\n// Confution file-scope injection v1; seed \(seed)\nprivate enum \(Self.prefix)\(identity.prefix(24)) {\n"
        for index in 0..<complexity {
            // Uncalled private functions contain only bounded integer-literal arithmetic.
            let value = (seed &+ UInt64(index)) % 10_000
            suffix += "    private static func fragment\(index)() {\n        let value = \(value)\n        _ = value &+ \(index + 1)\n    }\n"
        }
        suffix += "}\n"
        var replacement = source
        replacement.append(contentsOf: suffix.utf8)
        let candidate = RefactorCandidate(replacement: .init(relativePath: relativePath,
            expectedOriginalSHA256: hash, replacement: replacement), provenance: provenance)
        guard try await validator.validate(candidate).status == .passed else { throw SwiftInjectionError.invalidSyntax }
        return candidate
    }
}
