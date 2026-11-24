import Foundation

public actor ChangeStore {
    private let directory: URL
    private let beforeCommit: @Sendable (Int) throws -> Void
    public private(set) var recoveryDiagnostics: [String] = []

    public init(storageDirectory: URL) {
        directory = storageDirectory
        beforeCommit = { _ in }
    }

    init(storageDirectory: URL, beforeCommit: @escaping @Sendable (Int) throws -> Void) {
        directory = storageDirectory
        self.beforeCommit = beforeCommit
    }

    public func apply(_ changeSet: ChangeSet) async throws -> UUID {
        try await apply(changeSet, expectedRoot: nil, maxFileBytes: nil)
    }

    func apply(_ changeSet: ChangeSet, expectedRoot: (UInt64, UInt64)?, maxFileBytes: Int?) async throws -> UUID {
        func checkRoot() throws {
            guard let expectedRoot else { return }
            let url = changeSet.projectRoot
            guard url.standardizedFileURL.resolvingSymlinksInPath() == url else { throw ChangeError.invalidPath(url.path) }
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory,
                  (attributes[.systemNumber] as? NSNumber)?.uint64Value == expectedRoot.0,
                  (attributes[.systemFileNumber] as? NSNumber)?.uint64Value == expectedRoot.1 else { throw ChangeError.invalidPath(url.path) }
        }
        func read(_ file: URL) throws -> Data {
            let limit = min(maxFileBytes ?? PNGCarrier.maxCarrierBytes, PNGCarrier.maxCarrierBytes)
            return try StegoResourceLoader.readRegularFile(from: file, maxBytes: limit)
        }
        try checkRoot()
        let root = changeSet.projectRoot.standardizedFileURL.resolvingSymlinksInPath()
        let identity = try rootIdentity(root)
        var seen: Set<String> = []
        var originals: [Data] = []
        for item in changeSet.replacements {
            try Task.checkCancellation()
            guard item.replacement.count <= PNGCarrier.maxCarrierBytes else { throw ChangeError.invalidJournal }
            try checkRoot()
            guard seen.insert(item.relativePath.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
                throw ChangeError.duplicatePath(item.relativePath)
            }
            let file = try ChangeValidator.file(root: root, relativePath: item.relativePath)
            let data = try read(file)
            guard FileDigest.sha256(data) == item.expectedOriginalSHA256 else { throw ChangeError.conflict(item.relativePath) }
            originals.append(data)
        }
        let id = UUID()
        let transaction = directory.appendingPathComponent(id.uuidString)
        try privateDirectory(directory)
        try privateDirectory(transaction)
        var journal = ChangeJournal(transactionID: id, root: root, rootIdentity: identity, entries: [])
        for (index, item) in changeSet.replacements.enumerated() {
            let backupName = "\(index).backup"
            try privateWrite(originals[index], to: transaction.appendingPathComponent(backupName))
            let candidateName = "\(index).candidate"
            try privateWrite(item.replacement, to: transaction.appendingPathComponent(candidateName))
            journal.entries.append(.init(relativePath: item.relativePath, originalSHA256: item.expectedOriginalSHA256, appliedSHA256: FileDigest.sha256(item.replacement), backupName: backupName, candidateBackupName: candidateName, state: .pending))
        }
        try save(journal)
        for (index, item) in changeSet.replacements.enumerated() {
            try Task.checkCancellation()
            try beforeCommit(index)
            try checkRoot()
            let file = try ChangeValidator.file(root: root, relativePath: item.relativePath)
            guard FileDigest.sha256(try read(file)) == item.expectedOriginalSHA256 else { throw ChangeError.conflict(item.relativePath) }
            try checkRoot()
            try item.replacement.write(to: file, options: .atomic)
            journal.entries[index].state = .applied
            try save(journal)
        }
        return id
    }

    public func preview(_ changeSet: ChangeSet, maxFileBytes: Int = 10 * 1024 * 1024, maxTotalBytes: Int = 64 * 1024 * 1024) throws -> [ChangePreview] {
        guard maxFileBytes > 0, maxFileBytes < Int.max, maxTotalBytes > 0 else { throw ChangeError.invalidJournal }
        var retained = 0
        return try changeSet.replacements.map { item in
            let url = try ChangeValidator.file(root: changeSet.projectRoot, relativePath: item.relativePath)
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: maxFileBytes + 1) ?? Data()
            guard data.count <= maxFileBytes, item.replacement.count <= maxFileBytes,
                  data.count <= maxTotalBytes - retained else { throw ChangeError.invalidJournal }
            retained += data.count
            guard item.replacement.count <= maxTotalBytes - retained else { throw ChangeError.invalidJournal }
            retained += item.replacement.count
            guard FileDigest.sha256(data) == item.expectedOriginalSHA256 else { throw ChangeError.conflict(item.relativePath) }
            return ChangePreview(relativePath: item.relativePath, original: data, replacement: item.replacement)
        }
    }

    public func transactionSummary(id: UUID) throws -> TransactionSummary {
        let journal = try load(id)
        return TransactionSummary(id: id, root: journal.root, paths: journal.entries.map(\.relativePath))
    }

    func restoredCandidate(id: UUID, authorizedRoot: URL? = nil) throws -> (ChangeSet, (UInt64, UInt64)) {
        let journal = try load(id)
        if let authorizedRoot {
            guard authorizedRoot.standardizedFileURL == journal.root.standardizedFileURL else { throw ChangeError.invalidJournal }
        }
        guard let identity = journal.rootIdentity, try rootIdentity(journal.root) == identity,
              !journal.entries.isEmpty, journal.entries.count <= 1000,
              journal.entries.allSatisfy({ $0.state == .restored }) else { throw ChangeError.invalidJournal }
        var retained = 0
        let replacements = try journal.entries.map { entry in
            try Task.checkCancellation()
            guard let name = entry.candidateBackupName, !name.contains("/"), !name.contains("..") else { throw ChangeError.invalidJournal }
            let url = try ChangeValidator.file(root: directory, relativePath: "\(id.uuidString)/\(name)")
            let data = try StegoResourceLoader.readRegularFile(from: url, maxBytes: PNGCarrier.maxCarrierBytes)
            guard data.count <= 64 * 1_048_576 - retained, FileDigest.sha256(data) == entry.appliedSHA256 else { throw ChangeError.invalidBackup(entry.relativePath) }
            retained += data.count
            return FileReplacement(relativePath: entry.relativePath, expectedOriginalSHA256: entry.originalSHA256, replacement: data)
        }
        return (.init(projectRoot: journal.root, replacements: replacements), (identity.device, identity.inode))
    }

    /// Returns at most 1,000 eligible IDs. Unrelated/orphan entries do not
    /// invalidate history; callers can request subsequent UUID-ordered pages.
    public func restoredTransactions(after cursor: UUID? = nil) throws -> [UUID] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        var result: [UUID] = []
        guard let entries = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil,
            options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles]) else { throw ChangeError.invalidJournal }
        for case let url as URL in entries {
            try Task.checkCancellation()
            guard let id = UUID(uuidString: url.lastPathComponent),
                  cursor.map({ id.uuidString > $0.uuidString }) ?? true,
                  let journal = try? load(id),
                  !journal.entries.isEmpty, journal.entries.allSatisfy({ $0.state == .restored && $0.candidateBackupName != nil }) else { continue }
            result.append(id)
            if result.count > 1000 {
                result.sort { $0.uuidString < $1.uuidString }
                result.removeLast()
            }
        }
        return result.sorted { $0.uuidString < $1.uuidString }
    }

    public func restore(transactionID: UUID) async throws {
        var journal = try load(transactionID)
        func checkRoot() throws {
            guard let identity = journal.rootIdentity, try rootIdentity(journal.root) == identity else {
                throw ChangeError.invalidPath(journal.root.path)
            }
        }
        try checkRoot()
        // Preflight every file and backup before changing any file.
        for entry in journal.entries {
            try Task.checkCancellation()
            try checkRoot()
            let file = try ChangeValidator.file(root: journal.root, relativePath: entry.relativePath)
            let digest = FileDigest.sha256(try Data(contentsOf: file))
            guard digest == entry.originalSHA256 || digest == entry.appliedSHA256 else { throw ChangeError.conflict(entry.relativePath) }
            let backup = try backupData(entry, id: transactionID)
            guard FileDigest.sha256(backup) == entry.originalSHA256 else { throw ChangeError.invalidBackup(entry.relativePath) }
        }
        for index in journal.entries.indices {
            try Task.checkCancellation()
            try beforeCommit(index)
            try checkRoot()
            let entry = journal.entries[index]
            let file = try ChangeValidator.file(root: journal.root, relativePath: entry.relativePath)
            let digest = FileDigest.sha256(try Data(contentsOf: file))
            guard digest == entry.originalSHA256 || digest == entry.appliedSHA256 else { throw ChangeError.conflict(entry.relativePath) }
            if digest != entry.originalSHA256 {
                try checkRoot()
                try backupData(entry, id: transactionID).write(to: file, options: .atomic)
            }
            journal.entries[index].state = .restored
            try save(journal)
        }
    }

    public func pendingTransactions() throws -> [UUID] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        recoveryDiagnostics = []
        var pending: [UUID] = []
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            guard let id = UUID(uuidString: url.lastPathComponent) else { continue }
            do {
                if try load(id).entries.contains(where: { $0.state != .restored }) { pending.append(id) }
            } catch { recoveryDiagnostics.append("\(id): \(error.localizedDescription)") }
        }
        return pending.sorted { $0.uuidString < $1.uuidString }
    }

    private func backupData(_ entry: ChangeJournal.Entry, id: UUID) throws -> Data {
        guard !entry.backupName.contains("/"), !entry.backupName.contains("..") else { throw ChangeError.invalidJournal }
        let url = try ChangeValidator.file(root: directory, relativePath: "\(id.uuidString)/\(entry.backupName)")
        return try StegoResourceLoader.readRegularFile(from: url, maxBytes: PNGCarrier.maxCarrierBytes)
    }

    private func rootIdentity(_ root: URL) throws -> ChangeJournal.RootIdentity {
        guard root.standardizedFileURL.resolvingSymlinksInPath() == root else { throw ChangeError.invalidPath(root.path) }
        let attributes = try FileManager.default.attributesOfItem(atPath: root.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else { throw ChangeError.invalidPath(root.path) }
        return .init(device: device.uint64Value, inode: inode.uint64Value)
    }

    private func save(_ journal: ChangeJournal) throws {
        let data = try JSONEncoder().encode(journal)
        guard data.count <= 4 * 1_048_576 else { throw ChangeError.invalidJournal }
        try privateWrite(data, to: directory.appendingPathComponent(journal.transactionID.uuidString).appendingPathComponent("journal.json"))
    }

    private func privateDirectory(_ url: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private func privateWrite(_ data: Data, to url: URL) throws {
        // The private parent is established before any source bytes are written.
        try privateDirectory(url.deletingLastPathComponent())
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func load(_ id: UUID) throws -> ChangeJournal {
        let url = try ChangeValidator.file(root: directory, relativePath: "\(id.uuidString)/journal.json")
        let data = try StegoResourceLoader.readRegularFile(from: url, maxBytes: 4 * 1_048_576)
        let journal = try JSONDecoder().decode(ChangeJournal.self, from: data)
        guard (1...2).contains(journal.schemaVersion), journal.transactionID == id,
              journal.schemaVersion == 1 || journal.rootIdentity != nil else { throw ChangeError.invalidJournal }
        return journal
    }
}
