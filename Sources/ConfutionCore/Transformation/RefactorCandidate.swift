import Foundation

public struct CandidateProvenance: Codable, Sendable, Equatable {
    public let providerID: UUID
    public let modelID: String
    public let templateVersion: String

    public init(providerID: UUID, modelID: String, templateVersion: String) {
        self.providerID = providerID
        self.modelID = modelID
        self.templateVersion = templateVersion
    }
}

public enum CandidateError: Error, Sendable {
    case emptyOutput, ambiguousFencing, invalidText, outputLimit
}

/// Extraction is not syntax validation, semantic validation, or permission to apply.
public struct RefactorCandidate: Sendable {
    public let replacement: FileReplacement
    public let provenance: CandidateProvenance
    public var isSyntaxVerified: Bool { false }

    public static func extract(output: String, relativePath: String, originalSHA256: String,
                               provenance: CandidateProvenance, maxOutputBytes: Int = 1_048_576) throws -> RefactorCandidate {
        guard output.utf8.count <= maxOutputBytes else { throw CandidateError.outputLimit }
        guard !output.unicodeScalars.contains(where: { $0.value == 0 }) else { throw CandidateError.invalidText }
        var text = output
        if output.contains("```") {
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("```"), trimmed.hasSuffix("```"),
                  let newline = trimmed.firstIndex(of: "\n") else { throw CandidateError.ambiguousFencing }
            let opening = trimmed[..<newline]
            guard opening.dropFirst(3).allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "\r" }) else {
                throw CandidateError.ambiguousFencing
            }
            let start = trimmed.index(after: newline)
            let end = trimmed.index(trimmed.endIndex, offsetBy: -3)
            guard start <= end else { throw CandidateError.ambiguousFencing }
            text = String(trimmed[start..<end])
            guard !text.contains("```"), text.hasSuffix("\n") else { throw CandidateError.ambiguousFencing }
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CandidateError.emptyOutput }
        return RefactorCandidate(replacement: .init(relativePath: relativePath, expectedOriginalSHA256: originalSHA256, replacement: Data(text.utf8)), provenance: provenance)
    }
}
