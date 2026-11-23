import Foundation

public struct DartAnalysisResult: Sendable {
    public let replacementSHA256: String
    public let status: SyntaxValidationStatus
}

/// Self-contained Dart only. Does not analyze the user's project, resolve pub
/// dependencies or inherit analysis plugins/options. Not a project build.
public actor DartAnalysisValidator {
    private let runner: DartSyntaxValidator
    public init(executable: URL) { runner = DartSyntaxValidator(executable: executable, analysis: true) }

    public func validate(_ candidate: RefactorCandidate) async throws -> DartAnalysisResult {
        try Task.checkCancellation()
        let bytes = candidate.replacement.replacement
        guard bytes.count <= 1_048_576 else { throw CandidateError.outputLimit }
        let hash = FileDigest.sha256(bytes)
        guard candidate.replacement.relativePath.hasSuffix(".dart"), let text = String(data: bytes, encoding: .utf8),
              !["import", "export", "part", "augment", "\\u", "ignore", "@dart"].contains(where: { text.contains($0) }) else {
            return .init(replacementSHA256: hash, status: .unsupported)
        }
        let result = try await runner.validate(candidate)
        return .init(replacementSHA256: result.replacementSHA256, status: result.status)
    }
}
