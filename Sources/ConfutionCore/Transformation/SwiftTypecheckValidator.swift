import Foundation

/// Deliberately distinct from SyntaxValidationResult: a type-check result must
/// never be substituted for the parse-only application gate's authorization.
public struct SwiftTypecheckResult: Sendable {
    public let replacementSHA256: String
    public let status: SyntaxValidationStatus
}

/// Standalone standard-library-only checking. Not a project build or sandbox.
/// Conservative lexical rejection intentionally includes comments/strings:
/// unsupported is safer than accidentally loading dependency macros/plugins.
public actor SwiftTypecheckValidator {
    private let runner: SwiftSyntaxValidator
    private let maxInputBytes: Int

    public init() {
        maxInputBytes = 1_048_576
        runner = SwiftSyntaxValidator(timeout: .seconds(60), typecheck: true)
    }

    init(executable: URL = URL(fileURLWithPath: "/usr/bin/xcrun"), timeout: Duration = .seconds(60), maxInputBytes: Int = 1_048_576) {
        self.maxInputBytes = maxInputBytes
        runner = SwiftSyntaxValidator(executable: executable, timeout: timeout, maxInputBytes: maxInputBytes, typecheck: true)
    }

    public func validate(_ candidate: RefactorCandidate) async throws -> SwiftTypecheckResult {
        try Task.checkCancellation()
        let data = candidate.replacement.replacement
        guard maxInputBytes > 0, data.count <= maxInputBytes else { throw CandidateError.outputLimit }
        let hash = FileDigest.sha256(data)
        guard URL(fileURLWithPath: candidate.replacement.relativePath).pathExtension.lowercased() == "swift",
              let text = String(data: data, encoding: .utf8),
              !text.contains("import"), !text.contains("@"), !text.contains("#"),
              !text.contains("\\u{"), !text.contains("`"), !text.contains("macro") else {
            return .init(replacementSHA256: hash, status: .unsupported)
        }
        let result = try await runner.validate(candidate)
        return .init(replacementSHA256: result.replacementSHA256, status: result.status)
    }
}
