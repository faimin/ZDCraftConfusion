import Foundation

public struct StagedSourceConsent: Sendable, Identifiable {
    public let commitID: String?
    public let id: UUID
    public let root: URL
    public let relativePath: String
    public let objectID: String
    public let original: Data
    public let provider: ProviderConfiguration
    public let attributes: GitIndexAttributes
    public let protection: RefactorProtection
    public let chunking: RefactorChunking
}

/// Intentionally not FileReplacement/RefactorCandidate: it must not enter the
/// working-tree apply pipeline or erase unstaged edits by accident.
public struct StagedCandidate: Sendable {
    public let commitID: String?
    public let relativePath: String
    public let objectID: String
    public let original: Data
    public let replacement: Data
    public let provenance: CandidateProvenance
}

public actor StagedCandidateGate {
    private var pending: StagedSourceConsent?
    private var active: UUID?
    private let read: @Sendable (URL, String) async throws -> GitIndexBlob
    private let readAttributes: @Sendable (URL, String) async throws -> GitIndexAttributes
    private let commitID: String?
    public init() {
        commitID = nil
        let reader = GitIndexReader()
        read = { try await reader.read(projectRoot: $0, relativePath: $1) }
        readAttributes = { try await reader.attributes(projectRoot: $0, relativePath: $1) }
    }
    public init(commitID: String) {
        self.commitID = commitID
        let reader = GitCommitReader()
        readAttributes = { try await reader.attributes(root: $0, commitID: commitID, relativePath: $1) }
        read = { root, path in
            let blob = try await reader.read(root: root, commitID: commitID, relativePath: path)
            return GitIndexBlob(relativePath: blob.relativePath, objectID: blob.objectID, data: blob.data)
        }
    }
    init(read: @escaping @Sendable (URL, String) async throws -> GitIndexBlob) {
        self.read = read; commitID = nil
        readAttributes = { _, _ in .init(filter: "unspecified", workingTreeEncoding: "unspecified", endOfLine: "unspecified") }
    }

    public func prepare(root: URL, relativePath: String, provider: ProviderConfiguration,
                        protection: RefactorProtection = .none, chunking: RefactorChunking = .none) async throws -> StagedSourceConsent {
        pending = nil
        active = nil
        let request = UUID()
        preparation = request
        try provider.validate()
        let blob = try await read(root, relativePath)
        let attributes = try await readAttributes(root, relativePath)
        try Task.checkCancellation()
        guard preparation == request, !blob.data.contains(0), String(data: blob.data, encoding: .utf8) != nil,
              GitLFSPointer.inspect(blob.data) == .notPointer else {
            throw ProviderError.invalidConfiguration
        }
        let approval = StagedSourceConsent(commitID: commitID, id: UUID(), root: root, relativePath: relativePath, objectID: blob.objectID, original: blob.data, provider: provider, attributes: attributes, protection: protection, chunking: chunking)
        pending = approval
        return approval
    }

    private var preparation = UUID()
    public func discard(id: UUID) {
        if pending?.id == id { pending = nil; preparation = UUID() }
        if active == id { active = nil }
    }

    public func confirm(id: UUID, backend: any ModelBackend) async throws -> StagedCandidate {
        try Task.checkCancellation()
        guard let approval = pending, approval.id == id else { throw ProviderError.invalidConfiguration }
        pending = nil
        active = id
        defer { if active == id { active = nil } }
        let current = try await read(approval.root, approval.relativePath)
        let attributes = try await readAttributes(approval.root, approval.relativePath)
        try Task.checkCancellation()
        guard active == id else { throw ProviderError.invalidConfiguration }
        guard attributes == approval.attributes, current.objectID == approval.objectID, current.data == approval.original,
              let input = String(data: approval.original, encoding: .utf8) else { throw ProviderError.invalidConfiguration }
        // Same per-object rule as worktree refactoring: only names present in this blob are disclosed.
        let protectedNames = approval.protection.isEmpty ? [] : approval.protection.protectedNames(in: input, relativePath: approval.relativePath)
        let provenance = CandidateProvenance(providerID: approval.provider.id, modelID: approval.provider.modelID,
            templateVersion: approval.chunking.templateVersion(base: approval.protection.templateVersion(base: commitID == nil ? "refactor-v1-index" : "refactor-v1-commit")))
        let extracted: RefactorCandidate
        do {
            extracted = try await RefactorCoordinator.candidate(for: input, relativePath: approval.relativePath,
                originalSHA256: FileDigest.sha256(approval.original), backend: backend, provenance: provenance,
                protectedNames: protectedNames, chunking: approval.chunking, maxOutputBytes: 1_048_576, beforeLaterRequest: nil)
        } catch let failure as RefactorCoordinator.ChunkContextFailure { throw failure.underlying }
        return StagedCandidate(commitID: commitID, relativePath: approval.relativePath, objectID: approval.objectID, original: approval.original,
            replacement: extracted.replacement.replacement, provenance: provenance)
    }
}
