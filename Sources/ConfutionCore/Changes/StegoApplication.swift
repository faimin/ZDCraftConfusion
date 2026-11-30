import Foundation

public struct StegoApplicationApproval: Sendable, Identifiable {
    public let id: UUID
    public let root: URL
    public let previews: [ChangePreview]
}

/// Explicit existing-resource replacement only. No key/plaintext is recorded in
/// the journal. Batch application is recoverable, not filesystem-wide atomic.
public actor StegoApplication {
    private let store: ChangeStore
    private struct Pending {
        let approval: StegoApplicationApproval
        let changes: ChangeSet
        let device: UInt64
        let inode: UInt64
    }
    private var pending: Pending?
    private var inFlight = false

    public init(store: ChangeStore) { self.store = store }

    public func prepare(root: URL, replacements: [FileReplacement]) async throws -> StegoApplicationApproval {
        guard !inFlight else { throw StegoError.invalidContainer }
        inFlight = true; pending = nil
        defer { inFlight = false }
        try Task.checkCancellation()
        guard (1...32).contains(replacements.count) else { throw StegoError.sizeLimit }
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        let identity = try rootIdentity(root)
        var total = 0
        var seen: Set<String> = []
        for item in replacements {
            guard seen.insert(item.relativePath.precomposedStringWithCanonicalMapping.lowercased()).inserted,
                  let format = StegoCarrier.format(forPathExtension: URL(fileURLWithPath: item.relativePath).pathExtension),
                  StegoCarrier.format(of: item.replacement) == format,
                  item.replacement.count <= PNGCarrier.maxCarrierBytes else { throw StegoError.invalidCarrier }
            total += item.replacement.count
            guard total <= StegoShard.maxAggregateCarrierBytes else { throw StegoError.sizeLimit }
            _ = try StegoCarrier.extract(from: item.replacement)
        }
        let changes = ChangeSet(projectRoot: root, replacements: replacements)
        let previews = try await store.preview(changes, maxFileBytes: PNGCarrier.maxCarrierBytes,
            maxTotalBytes: 2 * StegoShard.maxAggregateCarrierBytes)
        try Task.checkCancellation()
        for preview in previews {
            // The project file must already be a structurally valid carrier of the same format.
            guard StegoCarrier.format(of: preview.original) == StegoCarrier.format(of: preview.replacement) else { throw StegoError.invalidCarrier }
            _ = try StegoCarrier.capacity(of: preview.original)
        }
        let approval = StegoApplicationApproval(id: UUID(), root: root, previews: previews)
        pending = Pending(approval: approval, changes: changes, device: identity.0, inode: identity.1)
        return approval
    }

    public func discard(id: UUID) { if pending?.approval.id == id { pending = nil } }

    public func confirm(id: UUID) async throws -> UUID {
        try Task.checkCancellation()
        guard !inFlight, let pending, pending.approval.id == id else { throw StegoError.invalidContainer }
        self.pending = nil; inFlight = true
        defer { inFlight = false }
        let identity = try rootIdentity(pending.approval.root)
        guard identity.0 == pending.device, identity.1 == pending.inode else { throw ChangeError.invalidPath(pending.approval.root.path) }
        return try await store.apply(pending.changes, expectedRoot: (pending.device, pending.inode), maxFileBytes: PNGCarrier.maxCarrierBytes)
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
