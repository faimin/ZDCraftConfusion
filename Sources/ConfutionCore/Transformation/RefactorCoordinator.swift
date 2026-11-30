import Foundation

public struct RefactorFailure: Sendable {
    public let relativePath: String
    public let reason: String
    public var kind: RefactorFailureKind = .unknown
}

public struct RefactorResult: Sendable {
    public let candidates: [RefactorCandidate]
    public let failures: [RefactorFailure]
    public var checkpointID: UUID? = nil
}

/// Caller must obtain explicit source-transmission consent before invoking.
/// Generates candidates only; never applies them or switches providers.
public actor RefactorCoordinator {
    static let systemPrompt = "Refactor the supplied source without changing behavior. Return only the complete replacement source. Preserve externally visible and dynamic interfaces. Do not include explanations."
    public init() {}

    public func generate(snapshot: ProjectSnapshot, paths: [String], backend: any ModelBackend,
                         provenance: CandidateProvenance, maxFileBytes: Int = 1_048_576,
                          maxOutputBytes: Int = 1_048_576, maxTotalCandidateBytes: Int = 33_554_432,
                           protection: RefactorProtection = .none,
                           beforeRequest: (@Sendable () throws -> Void)? = nil,
                           onCandidate: (@Sendable (RefactorCandidate) async throws -> Void)? = nil) async throws -> RefactorResult {
        guard paths.count <= 20_000, Set(paths).count == paths.count,
              maxFileBytes > 0, maxFileBytes < Int.max, maxOutputBytes > 0, maxTotalCandidateBytes > 0 else { throw ProviderError.invalidConfiguration }
        var candidates: [RefactorCandidate] = []
        var failures: [RefactorFailure] = []
        var retainedBytes = 0
        var budgetExhausted = false
        var stopped = false
        let files = Dictionary(snapshot.files.map { ($0.relativePath, $0) }, uniquingKeysWith: { first, _ in first })
        for path in paths {
            try Task.checkCancellation()
            let candidate: RefactorCandidate
            if stopped {
                failures.append(.init(relativePath: path, reason: RefactorFailureKind.notAttempted.message, kind: .notAttempted))
                continue
            }
            if budgetExhausted {
                failures.append(.init(relativePath: path, reason: RefactorFailureKind.aggregateLimit.message, kind: .aggregateLimit))
                continue
            }
            // Context failure is fatal, not an ordinary per-file model error.
            try beforeRequest?()
            do {
                guard let file = files[path] else { throw RefactorFailureKind.invalidSource }
                guard file.byteCount <= maxFileBytes else { throw RefactorFailureKind.inputLimit }
                let data: Data
                do {
                    let url = try ChangeValidator.file(root: snapshot.root, relativePath: path)
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    data = try handle.read(upToCount: maxFileBytes + 1) ?? Data()
                } catch { throw RefactorFailureKind.sourceUnreadable }
                guard data.count <= maxFileBytes else { throw RefactorFailureKind.inputLimit }
                guard FileDigest.sha256(data) == file.sha256 else { throw RefactorFailureKind.sourceChanged }
                guard let input = String(data: data, encoding: .utf8), !data.contains(0) else {
                    throw RefactorFailureKind.invalidSource
                }
                var output = ""
                var completed = false
                // Only names present in or detected from this file are named; no cross-file disclosure.
                let protectedNames = protection.isEmpty ? [] : protection.protectedNames(in: input, relativePath: path)
                let request = GenerationRequest(modelID: provenance.modelID,
                    systemPrompt: Self.systemPrompt + (RefactorProtection.promptSuffix(names: protectedNames) ?? ""), input: input)
                for try await event in backend.generate(request) {
                    try Task.checkCancellation()
                    switch event {
                    case .text(let text):
                        guard text.utf8.count <= maxOutputBytes, output.utf8.count <= maxOutputBytes - text.utf8.count else { throw CandidateError.outputLimit }
                        output += text
                    case .finished: completed = true
                    }
                    if completed { break }
                }
                guard completed else { throw ModelTransportError.truncatedStream }
                candidate = try RefactorCandidate.extract(output: output, relativePath: path,
                    originalSHA256: file.sha256, provenance: provenance, maxOutputBytes: maxOutputBytes)
                if !protectedNames.isEmpty {
                    guard let text = String(data: candidate.replacement.replacement, encoding: .utf8),
                          RefactorProtection.lost(names: protectedNames, original: input, candidate: text).isEmpty else {
                        throw RefactorFailureKind.protectedSymbolChanged
                    }
                }
                guard candidate.replacement.replacement.count <= maxTotalCandidateBytes - retainedBytes else {
                    budgetExhausted = true
                    throw RefactorFailureKind.aggregateLimit
                }
            } catch is CancellationError { throw CancellationError() }
            catch {
                try Task.checkCancellation()
                // Deliberately do not retain server errors, prompts or response bodies.
                let kind = RefactorFailureKind.classify(error)
                stopped = kind == .authentication || kind == .configuration
                failures.append(.init(relativePath: path, reason: kind.message, kind: kind))
                continue
            }
            // Persistence failure is fatal: do not silently send later files
            // after losing a promised checkpoint. Await before next request.
            try Task.checkCancellation()
            try await onCandidate?(candidate)
            retainedBytes += candidate.replacement.replacement.count
            candidates.append(candidate)
        }
        return RefactorResult(candidates: candidates, failures: failures)
    }
}
