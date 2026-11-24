import Foundation

public struct CandidateApplicationApproval: Identifiable, Sendable {
    public let id: UUID
    public let root: URL
    public let preview: ChangePreview
    public let provenance: CandidateProvenance
}

public struct BatchCandidateApplicationApproval: Identifiable, Sendable {
    public let id: UUID
    public let root: URL
    public let previews: [ChangePreview]
    public let provenance: [CandidateProvenance]
}

/// Reviewed application only; a parse pass is not a semantic guarantee.
public actor CandidateApplication {
    private let store: ChangeStore
    private struct Pending {
        let approval: CandidateApplicationApproval
        let changes: ChangeSet
        let device: UInt64
        let inode: UInt64
    }
    private var pending: Pending?
    private struct BatchPending {
        let approval: BatchCandidateApplicationApproval
        let changes: ChangeSet
        let device: UInt64
        let inode: UInt64
    }
    private var batchPending: BatchPending?
    private var inFlight = false

    public init(store: ChangeStore) { self.store = store }

    public func prepare(root: URL, candidate: RefactorCandidate, validation: SyntaxValidationResult?) async throws -> CandidateApplicationApproval {
        guard !inFlight else { throw ProviderError.invalidConfiguration }
        inFlight = true
        pending = nil
        batchPending = nil
        defer { inFlight = false }
        try Task.checkCancellation()
        guard let validation, validation.status == .passed,
              (candidate.replacement.relativePath.hasSuffix(".swift") && validation.language == .swift)
                || (candidate.replacement.relativePath.hasSuffix(".dart") && validation.language == .dart)
                || (candidate.replacement.relativePath.hasSuffix(".m") && validation.language == .objectiveC),
              validation.replacementSHA256 == FileDigest.sha256(candidate.replacement.replacement) else {
            throw ProviderError.invalidConfiguration
        }
        let boundRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let identity = try rootIdentity(boundRoot)
        let changes = ChangeSet(projectRoot: boundRoot, replacements: [candidate.replacement])
        let previews = try await store.preview(changes, maxFileBytes: 1_048_576)
        try Task.checkCancellation()
        guard let preview = previews.first else { throw ProviderError.invalidConfiguration }
        let approval = CandidateApplicationApproval(id: UUID(), root: boundRoot, preview: preview, provenance: candidate.provenance)
        pending = Pending(approval: approval, changes: changes, device: identity.0, inode: identity.1)
        return approval
    }

    public func discard(id: UUID) {
        if pending?.approval.id == id { pending = nil }
        if batchPending?.approval.id == id { batchPending = nil }
    }

    public func prepareBatch(root: URL, candidates: [RefactorCandidate],
                             validations: [String: SyntaxValidationResult]) async throws -> BatchCandidateApplicationApproval {
        guard !inFlight else { throw ProviderError.invalidConfiguration }
        inFlight = true
        pending = nil; batchPending = nil
        defer { inFlight = false }
        try Task.checkCancellation()
        guard (1...200).contains(candidates.count) else { throw ProviderError.invalidConfiguration }
        var seen: Set<String> = []
        var retained = 0
        for candidate in candidates {
            let item = candidate.replacement
            guard seen.insert(item.relativePath.precomposedStringWithCanonicalMapping.lowercased()).inserted,
                  item.replacement.count <= 1_048_576,
                  item.replacement.count <= 32 * 1_048_576 - retained,
                  let validation = validations[item.relativePath], validation.status == .passed,
                  (item.relativePath.hasSuffix(".swift") && validation.language == .swift)
                    || (item.relativePath.hasSuffix(".dart") && validation.language == .dart)
                    || (item.relativePath.hasSuffix(".m") && validation.language == .objectiveC),
                  validation.replacementSHA256 == FileDigest.sha256(item.replacement) else {
                throw ProviderError.invalidConfiguration
            }
            retained += item.replacement.count
        }
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        let identity = try rootIdentity(root)
        let changes = ChangeSet(projectRoot: root, replacements: candidates.map(\.replacement))
        let previews = try await store.preview(changes, maxFileBytes: 1_048_576, maxTotalBytes: 32 * 1_048_576)
        try Task.checkCancellation()
        let approval = BatchCandidateApplicationApproval(id: UUID(), root: root, previews: previews,
            provenance: candidates.map(\.provenance))
        batchPending = BatchPending(approval: approval, changes: changes, device: identity.0, inode: identity.1)
        return approval
    }

    public func confirmBatch(id: UUID) async throws -> UUID {
        try Task.checkCancellation()
        guard !inFlight, let prepared = batchPending, prepared.approval.id == id else { throw ProviderError.invalidConfiguration }
        batchPending = nil; inFlight = true
        defer { inFlight = false }
        let identity = try rootIdentity(prepared.approval.root)
        guard identity.0 == prepared.device, identity.1 == prepared.inode else { throw ChangeError.invalidPath(prepared.approval.root.path) }
        return try await store.apply(prepared.changes, expectedRoot: (prepared.device, prepared.inode), maxFileBytes: 1_048_576)
    }

    public func confirm(id: UUID) async throws -> UUID {
        try Task.checkCancellation()
        guard !inFlight, let prepared = pending, prepared.approval.id == id else { throw ProviderError.invalidConfiguration }
        pending = nil
        inFlight = true
        defer { inFlight = false }
        let identity = try rootIdentity(prepared.approval.root)
        guard identity.0 == prepared.device, identity.1 == prepared.inode else { throw ChangeError.invalidPath(prepared.approval.root.path) }
        return try await store.apply(prepared.changes, expectedRoot: (prepared.device, prepared.inode), maxFileBytes: 1_048_576)
    }

    private func rootIdentity(_ root: URL) throws -> (UInt64, UInt64) {
        guard root.standardizedFileURL.resolvingSymlinksInPath() == root else { throw ChangeError.invalidPath(root.path) }
        let attributes = try FileManager.default.attributesOfItem(atPath: root.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else { throw ChangeError.invalidPath(root.path) }
        return (device.uint64Value, inode.uint64Value)
    }
}
