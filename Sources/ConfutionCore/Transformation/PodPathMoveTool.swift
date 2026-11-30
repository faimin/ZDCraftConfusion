import Foundation
import Darwin

public struct PodPathMoveApproval: Identifiable, Sendable {
    public let id: UUID
    public let root: URL
    public let source: String
    public let destination: String
    public let previews: [ChangePreview]
}

public struct PodPathMoveRecovery: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let root: URL
    public let source: String
    public let destination: String
    public let reviewID: UUID
}

public struct PodPathMoveTransactionSummary: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let root: URL
    public let source: String
    public let destination: String
}

/// Restricted local Pod directory move, independently journaled for explicit recovery.
/// Paths have 1...4 safe components; parents must already exist, are never created, and
/// their identities are bound for nested paths (schema 2). Top-level moves keep schema 1.
/// Does not rename modules/spec files or run Ruby, dependency tools or project scripts.
public actor PodPathMoveTool {
    private struct Identity: Codable, Equatable {
        let device: UInt64
        let inode: UInt64
    }
    private struct Journal: Codable {
        var schemaVersion = 1
        let id: UUID
        let root: URL
        let rootIdentity: Identity
        let directoryIdentity: Identity
        let source: String
        let destination: String
        let tree: [String: String]
        let original: Data
        let replacement: Data
        var restored = false
        var sourceParentIdentity: Identity? = nil
        var destinationParentIdentity: Identity? = nil
    }
    private let storage: URL
    private let afterMove: @Sendable () throws -> Void
    private var pending: (PodPathMoveApproval, Journal)?

    public init(storageDirectory: URL) {
        storage = storageDirectory.standardizedFileURL
        afterMove = {}
    }
    init(storageDirectory: URL, afterMove: @escaping @Sendable () throws -> Void) {
        storage = storageDirectory.standardizedFileURL
        self.afterMove = afterMove
    }

    public func prepare(root: URL, source: String, destination: String) async throws -> PodPathMoveApproval {
        pending = nil
        try Task.checkCancellation()
        guard distinct(source, destination) else { throw ChangeError.invalidJournal }
        let root = root.standardizedFileURL
        let rootIdentity = try identity(root)
        guard !storage.path.hasPrefix(root.path + "/"), storage != root else { throw ChangeError.invalidJournal }
        let nested = source.contains("/") || destination.contains("/")
        let parents = nested ? (try identity(parent(root, source)), try identity(parent(root, destination))) : nil
        try absent(root.appendingPathComponent(destination))
        let directory = root.appendingPathComponent(source)
        let directoryIdentity = try identity(directory)
        let tree = try inventory(directory)
        guard tree.keys.contains(where: { !$0.contains("/") && $0.hasSuffix(".podspec") }) else { throw ChangeError.invalidJournal }
        let original = try read(root.appendingPathComponent("Podfile"))
        let replacement = try rewrite(original, source: source, destination: destination)
        let approval = PodPathMoveApproval(id: UUID(), root: root, source: source, destination: destination,
            previews: [.init(relativePath: "Podfile", original: original, replacement: replacement)])
        var journal = Journal(id: UUID(), root: root, rootIdentity: rootIdentity, directoryIdentity: directoryIdentity,
            source: source, destination: destination, tree: tree, original: original, replacement: replacement)
        if let parents {
            journal.schemaVersion = 2
            journal.sourceParentIdentity = parents.0
            journal.destinationParentIdentity = parents.1
        }
        try verify(journal, at: source)
        pending = (approval, journal)
        return approval
    }

    public func discard(id: UUID) { if pending?.0.id == id { pending = nil } }

    public func confirm(id: UUID) async throws -> UUID {
        guard let (approval, journal) = pending, approval.id == id else { throw ChangeError.invalidJournal }
        pending = nil
        try Task.checkCancellation()
        try verify(journal, at: journal.source)
        try absent(journal.root.appendingPathComponent(journal.destination))
        guard try read(journal.root.appendingPathComponent("Podfile")) == journal.original else { throw ChangeError.conflict("Podfile") }
        try save(journal)
        try verify(journal, at: journal.source)
        try move(journal.root.appendingPathComponent(journal.source), journal.root.appendingPathComponent(journal.destination))
        try afterMove()
        try Task.checkCancellation()
        try verify(journal, at: journal.destination)
        guard try read(journal.root.appendingPathComponent("Podfile")) == journal.original else { throw ChangeError.conflict("Podfile") }
        try journal.replacement.write(to: journal.root.appendingPathComponent("Podfile"), options: .atomic)
        return journal.id
    }

    public func restore(transactionID: UUID) async throws {
        var journal = try load(transactionID)
        let podfile = journal.root.appendingPathComponent("Podfile")
        let current = try read(podfile)
        guard current == journal.original || current == journal.replacement else { throw ChangeError.conflict("Podfile") }
        let source = journal.root.appendingPathComponent(journal.source)
        let destination = journal.root.appendingPathComponent(journal.destination)
        if exists(source) {
            try absent(destination)
            try verify(journal, at: journal.source)
        } else {
            try verify(journal, at: journal.destination)
            try absent(source)
            try Task.checkCancellation()
            try move(destination, source)
        }
        try verify(journal, at: journal.source)
        let latest = try read(podfile)
        guard latest == journal.original || latest == journal.replacement else { throw ChangeError.conflict("Podfile") }
        if latest != journal.original { try journal.original.write(to: podfile, options: .atomic) }
        journal.restored = true
        try save(journal)
    }

    public func pendingTransactions() throws -> [UUID] {
        guard exists(storage) else { return [] }
        _ = try identity(storage)
        return try FileManager.default.contentsOfDirectory(at: storage, includingPropertiesForKeys: nil)
            .compactMap { url -> UUID? in
                guard url.pathExtension == "json", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
                return try load(id).restored ? nil : id
            }.sorted { $0.uuidString < $1.uuidString }
    }

    public func pendingTransactionSummaries() throws -> [PodPathMoveTransactionSummary] {
        try pendingTransactions().compactMap { id in
            let journal = try load(id)
            return .init(id: id, root: journal.root, source: journal.source, destination: journal.destination)
        }
    }

    /// Reads scope only; restore revalidates the journal and complete tree before writing.
    public func recovery(transactionID: UUID, root: URL) throws -> PodPathMoveRecovery {
        let journal = try load(transactionID)
        guard !journal.restored, journal.root == root.standardizedFileURL,
              try identity(root.standardizedFileURL) == journal.rootIdentity else { throw ChangeError.invalidJournal }
        return .init(id: journal.id, root: root.standardizedFileURL, source: journal.source,
                     destination: journal.destination, reviewID: UUID())
    }

    private func safe(_ value: String) -> Bool {
        value.utf8.count <= 200 && value.range(of: "^[A-Za-z][A-Za-z0-9_-]{0,99}(/[A-Za-z][A-Za-z0-9_-]{0,99}){0,3}$", options: .regularExpression) != nil
    }
    /// Neither path may equal (case-insensitively) or contain the other.
    private func distinct(_ source: String, _ destination: String) -> Bool {
        guard safe(source), safe(destination) else { return false }
        let a = source.lowercased(), b = destination.lowercased()
        return a != b && !a.hasPrefix(b + "/") && !b.hasPrefix(a + "/")
    }
    private func parent(_ root: URL, _ path: String) -> URL {
        root.appendingPathComponent(path).deletingLastPathComponent().standardizedFileURL
    }
    /// Nested journals re-verify that both parent directories are the reviewed ones.
    private func verifyParents(_ journal: Journal) throws {
        guard let source = journal.sourceParentIdentity, let destination = journal.destinationParentIdentity else { return }
        guard try identity(parent(journal.root, journal.source)) == source,
              try identity(parent(journal.root, journal.destination)) == destination else { throw ChangeError.conflict("parent") }
    }
    private func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }
    private func absent(_ url: URL) throws {
        guard !exists(url) else { throw ChangeError.conflict(url.lastPathComponent) }
    }
    private func identity(_ url: URL) throws -> Identity {
        guard url.standardizedFileURL.path == url.path, url.resolvingSymlinksInPath().path == url.path else { throw ChangeError.invalidPath(url.path) }
        let a = try FileManager.default.attributesOfItem(atPath: url.path)
        guard a[.type] as? FileAttributeType == .typeDirectory,
              let device = a[.systemNumber] as? NSNumber, let inode = a[.systemFileNumber] as? NSNumber else { throw ChangeError.invalidPath(url.path) }
        return .init(device: device.uint64Value, inode: inode.uint64Value)
    }
    private func read(_ url: URL) throws -> Data {
        guard url.resolvingSymlinksInPath().path == url.path else { throw ChangeError.invalidPath(url.path) }
        return try StegoResourceLoader.readRegularFile(from: url, maxBytes: 1_048_576)
    }
    private func rewrite(_ bytes: Data, source: String, destination: String) throws -> Data {
        guard let text = String(data: bytes, encoding: .utf8),
              text.range(of: "^pod '[A-Za-z][A-Za-z0-9_]*', :path => '\(source)'\\n?$", options: .regularExpression) != nil else {
            throw ChangeError.invalidJournal
        }
        return Data(text.replacingOccurrences(of: ":path => '\(source)'", with: ":path => '\(destination)'").utf8)
    }
    private func inventory(_ directory: URL) throws -> [String: String] {
        _ = try identity(directory)
        var result: [String: String] = [:], normalized: Set<String> = []
        var total = 0
        func walk(_ parent: URL, prefix: String, depth: Int) throws {
            guard depth <= 16 else { throw ChangeError.invalidJournal }
            for entry in try FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil) {
                try Task.checkCancellation()
                let name = entry.lastPathComponent
                let url = parent.appendingPathComponent(name)
                guard name.utf8.count <= 128, name.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil,
                      name != ".", name != "..", result.count < 1000 else { throw ChangeError.invalidPath(url.path) }
                let path = prefix + name
                guard normalized.insert(path.lowercased()).inserted else { throw ChangeError.duplicatePath(path) }
                let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
                if attrs[.type] as? FileAttributeType == .typeDirectory {
                    result[path] = "directory"
                    _ = try identity(url)
                    try walk(url, prefix: path + "/", depth: depth + 1)
                } else {
                    guard attrs[.type] as? FileAttributeType == .typeRegular,
                          (attrs[.referenceCount] as? NSNumber)?.intValue == 1 else { throw ChangeError.invalidPath(path) }
                    let data = try read(url)
                    guard data.count <= 8 * 1_048_576 - total else { throw ChangeError.invalidJournal }
                    total += data.count
                    result[path] = FileDigest.sha256(data)
                }
            }
        }
        try walk(directory, prefix: "", depth: 0)
        return result
    }
    private func verify(_ journal: Journal, at path: String) throws {
        try verifyParents(journal)
        guard try identity(journal.root) == journal.rootIdentity,
              try identity(journal.root.appendingPathComponent(path)) == journal.directoryIdentity,
              try inventory(journal.root.appendingPathComponent(path)) == journal.tree else { throw ChangeError.conflict(path) }
    }
    private func move(_ source: URL, _ destination: URL) throws {
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else { throw ChangeError.conflict(destination.lastPathComponent) }
    }
    private func save(_ journal: Journal) throws {
        if !exists(storage) {
            try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        _ = try identity(storage)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: storage.path)
        let file = storage.appendingPathComponent(journal.id.uuidString + ".json")
        if exists(file) { _ = try readJournal(file) }
        let data = try JSONEncoder().encode(journal)
        guard data.count <= 4 * 1_048_576 else { throw ChangeError.invalidJournal }
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    private func readJournal(_ url: URL) throws -> Data {
        guard url.resolvingSymlinksInPath() == url else { throw ChangeError.invalidJournal }
        return try StegoResourceLoader.readRegularFile(from: url, maxBytes: 4 * 1_048_576)
    }
    private func load(_ id: UUID) throws -> Journal {
        _ = try identity(storage)
        let journal = try JSONDecoder().decode(Journal.self, from: readJournal(storage.appendingPathComponent(id.uuidString + ".json")))
        let nested = journal.source.contains("/") || journal.destination.contains("/")
        let parentsBound = journal.sourceParentIdentity != nil && journal.destinationParentIdentity != nil
        let parentsAbsent = journal.sourceParentIdentity == nil && journal.destinationParentIdentity == nil
        guard (journal.schemaVersion == 1 && !nested && parentsAbsent) || (journal.schemaVersion == 2 && nested && parentsBound),
              journal.id == id, distinct(journal.source, journal.destination), journal.tree.count <= 1000,
              journal.original.count <= 1_048_576, journal.replacement.count <= 1_048_576,
              try rewrite(journal.original, source: journal.source, destination: journal.destination) == journal.replacement,
              !storage.path.hasPrefix(journal.root.path + "/"), storage != journal.root else { throw ChangeError.invalidJournal }
        return journal
    }
}
