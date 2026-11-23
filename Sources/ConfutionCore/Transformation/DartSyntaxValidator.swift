import Foundation

/// Formatter parser only: no analyzer, pub get, build or project execution.
/// The explicitly selected installed runtime must be trusted, not sandboxed.
public actor DartSyntaxValidator {
    private let executable: URL
    public init(executable: URL) { self.executable = executable }

    public func validate(_ candidate: RefactorCandidate) async throws -> SyntaxValidationResult {
        try Task.checkCancellation()
        let data = candidate.replacement.replacement
        guard data.count <= 1_048_576 else { throw CandidateError.outputLimit }
        let hash = FileDigest.sha256(data)
        func result(_ status: SyntaxValidationStatus) -> SyntaxValidationResult { .init(replacementSHA256: hash, status: status, language: .dart) }
        guard candidate.replacement.relativePath.hasSuffix(".dart") else { return result(.unsupported) }
        guard executable.isFileURL, executable.path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: executable.path) else { return result(.unavailable) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionDart-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("Candidate.dart")
        try data.write(to: source, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.path)
        do {
            let process = try await OwnedProcessRunner.run(executable: executable,
                arguments: ["format", "--output=none", "--", source.path], directory: dir,
                environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": dir.path, "TMPDIR": dir.path,
                    "CI": "true", "DART_SUPPRESS_ANALYTICS": "true", "FLUTTER_SUPPRESS_ANALYTICS": "true"],
                maxOutputBytes: 65_536, timeout: .seconds(30))
            try Task.checkCancellation()
            return result(process.exitCode == 0 ? .passed : .failed)
        } catch is CancellationError { throw CancellationError() }
        catch OwnedProcessError.timedOut { return result(.timedOut) }
        catch { return result(.unavailable) }
    }
}
