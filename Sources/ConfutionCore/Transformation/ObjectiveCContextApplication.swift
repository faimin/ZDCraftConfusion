import Foundation

/// Explicit review of a closed local compilation context, including headers.
/// Does not lock unchanged context files against concurrent external writers.
public actor ObjectiveCContextApplication {
    private struct Pending {
        let approval: BatchCandidateApplicationApproval
        let snapshot: ProjectSnapshot
        let manifest: ObjectiveCSourceManifest
        let candidates: [RefactorCandidate]
        let device: UInt64
        let inode: UInt64
    }
    private let store: ChangeStore
    private let validateContext: @Sendable (ProjectSnapshot, [RefactorCandidate]) async throws -> SyntaxValidationStatus
    private var pending: Pending?
    private var inFlight = false
    private var revision = UUID()

    public init(store: ChangeStore) {
        self.store = store
        validateContext = { snapshot, candidates in
            try await ObjectiveCContextValidator().validate(snapshot: snapshot, candidates: candidates)
        }
    }

    init(store: ChangeStore, validateContext: @escaping @Sendable (ProjectSnapshot, [RefactorCandidate]) async throws -> SyntaxValidationStatus) {
        self.store = store
        self.validateContext = validateContext
    }

    public func prepare(snapshot: ProjectSnapshot, candidates: [RefactorCandidate]) async throws -> BatchCandidateApplicationApproval {
        guard !inFlight else { throw ProviderError.invalidConfiguration }
        pending = nil
        revision = UUID()
        let operation = revision
        inFlight = true
        defer { inFlight = false }
        try Task.checkCancellation()
        let manifest = try ObjectiveCSourceManifest(snapshot: snapshot)
        _ = try manifest.sources(overlaying: candidates)
        let attributes = try FileManager.default.attributesOfItem(atPath: manifest.root.path)
        guard let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else { throw ChangeError.invalidPath(manifest.root.path) }
        try manifest.recheck()
        guard try await validateContext(snapshot, candidates) == .passed else {
            throw SwiftSymbolError.compilerFailure
        }
        let changes = ChangeSet(projectRoot: manifest.root, replacements: candidates.map(\.replacement))
        let previews = try await store.preview(changes, maxFileBytes: 1_048_576, maxTotalBytes: 8 * 1_048_576)
        try Task.checkCancellation()
        try manifest.recheck()
        guard revision == operation else { throw ProviderError.invalidConfiguration }
        let approval = BatchCandidateApplicationApproval(id: UUID(), root: manifest.root, previews: previews, provenance: candidates.map(\.provenance))
        pending = .init(approval: approval, snapshot: snapshot, manifest: manifest, candidates: candidates,
                        device: device.uint64Value, inode: inode.uint64Value)
        return approval
    }

    /// Also invalidates a suspended preparation, whose approval ID is not yet published.
    public func discard(id: UUID) {
        revision = UUID()
        if pending?.approval.id == id { pending = nil }
    }

    public func confirm(id: UUID) async throws -> UUID {
        try Task.checkCancellation()
        guard !inFlight, let prepared = pending, prepared.approval.id == id else { throw ProviderError.invalidConfiguration }
        pending = nil
        inFlight = true
        let operation = revision
        defer { inFlight = false }
        try prepared.manifest.recheck()
        guard try await validateContext(prepared.snapshot, prepared.candidates) == .passed else {
            throw SwiftSymbolError.compilerFailure
        }
        try Task.checkCancellation()
        try prepared.manifest.recheck()
        guard operation == revision else { throw ProviderError.invalidConfiguration }
        return try await store.apply(.init(projectRoot: prepared.manifest.root, replacements: prepared.candidates.map(\.replacement)),
                                     expectedRoot: (prepared.device, prepared.inode), maxFileBytes: 1_048_576)
    }
}
