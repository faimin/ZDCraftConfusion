import Foundation

public struct VersionSwitchApproval: Identifiable, Sendable {
    public let id: UUID
    public let sourceTransactionID: UUID
    public let root: URL
    public let previews: [ChangePreview]
}

/// Reapplying a restored candidate is a new reviewed transaction, never a
/// silent rewrite of the original journal or a renewed generation request.
public actor VersionSwitchGate {
    private let store: ChangeStore
    private struct Pending {
        let approval: VersionSwitchApproval
        let changes: ChangeSet
        let identity: (UInt64, UInt64)
    }
    private var pending: Pending?
    private var revision = UUID()
    public init(store: ChangeStore) { self.store = store }

    public func prepare(transactionID: UUID, authorizedRoot: URL? = nil) async throws -> VersionSwitchApproval {
        pending = nil
        let request = UUID(); revision = request
        let (changes, identity) = try await store.restoredCandidate(id: transactionID, authorizedRoot: authorizedRoot)
        let previews = try await store.preview(changes, maxFileBytes: PNGCarrier.maxCarrierBytes, maxTotalBytes: 128 * 1_048_576)
        try Task.checkCancellation()
        guard revision == request else { throw CancellationError() }
        let approval = VersionSwitchApproval(id: UUID(), sourceTransactionID: transactionID, root: changes.projectRoot, previews: previews)
        pending = .init(approval: approval, changes: changes, identity: identity)
        return approval
    }

    public func discard(id: UUID) { if pending?.approval.id == id { pending = nil; revision = UUID() } }

    public func confirm(id: UUID) async throws -> UUID {
        try Task.checkCancellation()
        guard let item = pending, item.approval.id == id else { throw ChangeError.invalidJournal }
        pending = nil; revision = UUID()
        return try await store.apply(item.changes, expectedRoot: item.identity, maxFileBytes: PNGCarrier.maxCarrierBytes)
    }
}
