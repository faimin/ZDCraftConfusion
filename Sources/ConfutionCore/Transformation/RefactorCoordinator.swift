import Foundation

public struct RefactorFailure: Sendable {
    public let relativePath: String
    public let reason: String
}

public struct RefactorResult: Sendable {
    public let candidates: [RefactorCandidate]
    public let failures: [RefactorFailure]
    public var checkpointID: UUID? = nil
}

/// Caller must obtain explicit source-transmission consent before invoking.
/// Generates candidates only; never applies them or switches providers.
public actor RefactorCoordinator {
    public init() {}

    public func generate(snapshot: ProjectSnapshot, paths: [String], backend: any ModelBackend,
                         provenance: CandidateProvenance, maxFileBytes: Int = 1_048_576,
                          maxOutputBytes: Int = 1_048_576, maxTotalCandidateBytes: Int = 33_554_432,
                          onCandidate: (@Sendable (RefactorCandidate) async throws -> Void)? = nil) async throws -> RefactorResult {
        guard paths.count <= 20_000, Set(paths).count == paths.count,
              maxFileBytes > 0, maxFileBytes < Int.max, maxOutputBytes > 0, maxTotalCandidateBytes > 0 else { throw ProviderError.invalidConfiguration }
        var candidates: [RefactorCandidate] = []
        var failures: [RefactorFailure] = []
        var retainedBytes = 0
        var budgetExhausted = false
        let files = Dictionary(snapshot.files.map { ($0.relativePath, $0) }, uniquingKeysWith: { first, _ in first })
        for path in paths {
            try Task.checkCancellation()
            let candidate: RefactorCandidate
            if budgetExhausted {
                failures.append(.init(relativePath: path, reason: "候选总大小已达上限；未发送此文件。"))
                continue
            }
            do {
                guard let file = files[path], file.byteCount <= maxFileBytes else { throw ProviderError.invalidConfiguration }
                let url = try ChangeValidator.file(root: snapshot.root, relativePath: path)
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: maxFileBytes + 1) ?? Data()
                guard data.count <= maxFileBytes, FileDigest.sha256(data) == file.sha256,
                      let input = String(data: data, encoding: .utf8), !input.unicodeScalars.contains(where: { $0.value == 0 }) else {
                    throw ProviderError.invalidConfiguration
                }
                var output = ""
                var completed = false
                let request = GenerationRequest(modelID: provenance.modelID,
                    systemPrompt: "Refactor the supplied source without changing behavior. Return only the complete replacement source. Preserve externally visible and dynamic interfaces. Do not include explanations.", input: input)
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
                guard candidate.replacement.replacement.count <= maxTotalCandidateBytes - retainedBytes else {
                    budgetExhausted = true
                    throw CandidateError.outputLimit
                }
            } catch is CancellationError { throw CancellationError() }
            catch {
                try Task.checkCancellation()
                // Deliberately do not retain server errors, prompts or response bodies.
                failures.append(.init(relativePath: path, reason: "文件校验、模型请求或输出验证失败；未修改文件。"))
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
