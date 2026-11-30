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
    /// Weighted runs: one checkpoint per destination.
    public var checkpointIDs: [UUID] = []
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
                           chunking: RefactorChunking = .none,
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
                // Only names present in or detected from this file are named; no cross-file disclosure.
                let protectedNames = protection.isEmpty ? [] : protection.protectedNames(in: input, relativePath: path)
                candidate = try await Self.candidate(for: input, relativePath: path, originalSHA256: file.sha256, backend: backend,
                    provenance: provenance, protectedNames: protectedNames, chunking: chunking, maxOutputBytes: maxOutputBytes,
                    beforeLaterRequest: beforeRequest)
                guard candidate.replacement.replacement.count <= maxTotalCandidateBytes - retainedBytes else {
                    budgetExhausted = true
                    throw RefactorFailureKind.aggregateLimit
                }
            } catch is CancellationError { throw CancellationError() }
            catch let failure as ChunkContextFailure { throw failure.underlying }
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

    /// Wraps a caller context failure raised between chunks so it stays fatal, not per-file.
    struct ChunkContextFailure: Error { let underlying: any Error }

    /// One reviewed source object to one candidate. Unchunked inputs send exactly the legacy
    /// request. Chunked inputs send ordered parts; each part names only protected names present
    /// in it and any loss refuses before later parts are sent. Whitespace-only parts are kept
    /// verbatim without a request. No partial candidate is ever returned.
    static func candidate(for input: String, relativePath: String, originalSHA256: String, backend: any ModelBackend,
                          provenance: CandidateProvenance, protectedNames: [String], chunking: RefactorChunking,
                          maxOutputBytes: Int, beforeLaterRequest: (@Sendable () throws -> Void)?) async throws -> RefactorCandidate {
        let chunks: [String]
        if let limit = chunking.maxChunkBytes {
            chunks = try RefactorChunking.plan(input, relativePath: relativePath, maxChunkBytes: limit)
        } else {
            chunks = [input]
        }
        if chunks.count == 1 {
            let output = try await collect(backend: backend, request: .init(modelID: provenance.modelID,
                systemPrompt: systemPrompt + (RefactorProtection.promptSuffix(names: protectedNames) ?? ""), input: input),
                maxOutputBytes: maxOutputBytes)
            let candidate = try RefactorCandidate.extract(output: output, relativePath: relativePath,
                originalSHA256: originalSHA256, provenance: provenance, maxOutputBytes: maxOutputBytes)
            try checkProtected(protectedNames, original: input, candidate: candidate.replacement.replacement)
            return candidate
        }
        var assembled = ""
        var assembledBytes = 0
        var sent = false
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            var text = chunk
            if !chunk.allSatisfy(\.isWhitespace) {
                if sent {
                    do { try beforeLaterRequest?() } catch { throw ChunkContextFailure(underlying: error) }
                }
                sent = true
                let present = RefactorProtection.occurrences(of: protectedNames, in: chunk)
                let names = protectedNames.filter { present[$0, default: 0] > 0 }
                let remaining = maxOutputBytes - assembledBytes
                guard remaining > 0 else { throw CandidateError.outputLimit }
                let output = try await collect(backend: backend, request: .init(modelID: provenance.modelID,
                    systemPrompt: systemPrompt + RefactorChunking.prompt(part: index + 1, of: chunks.count) +
                        (RefactorProtection.promptSuffix(names: names) ?? ""), input: chunk), maxOutputBytes: remaining)
                let part = try RefactorCandidate.extract(output: output, relativePath: relativePath,
                    originalSHA256: originalSHA256, provenance: provenance, maxOutputBytes: remaining)
                text = String(decoding: part.replacement.replacement, as: UTF8.self)
                if chunk.hasSuffix("\n"), !text.hasSuffix("\n") { text += "\n" }
                try checkProtected(names, original: chunk, candidate: Data(text.utf8))
            }
            guard text.utf8.count <= maxOutputBytes - assembledBytes else { throw CandidateError.outputLimit }
            assembled += text
            assembledBytes += text.utf8.count
        }
        return RefactorCandidate(replacement: .init(relativePath: relativePath, expectedOriginalSHA256: originalSHA256,
            replacement: Data(assembled.utf8)), provenance: provenance)
    }

    private static func checkProtected(_ names: [String], original: String, candidate: Data) throws {
        guard !names.isEmpty else { return }
        guard let text = String(data: candidate, encoding: .utf8),
              RefactorProtection.lost(names: names, original: original, candidate: text).isEmpty else {
            throw RefactorFailureKind.protectedSymbolChanged
        }
    }

    private static func collect(backend: any ModelBackend, request: GenerationRequest, maxOutputBytes: Int) async throws -> String {
        var output = ""
        var completed = false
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
        return output
    }
}
