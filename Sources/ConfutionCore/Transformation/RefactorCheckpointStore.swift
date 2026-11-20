import Foundation

public struct RefactorResumeState: Sendable {
    public let candidates: [RefactorCandidate]
    public let remainingPaths: [String]
}

public struct RefactorCheckpointSummary: Sendable, Identifiable {
    public let id: UUID
    public let root: URL
    public let paths: [String]
    public let provenance: CandidateProvenance
    public let completedCount: Int
    public let candidateBytes: Int
    public let revision: String
}

/// Local candidate storage, never a persisted authorization or validation pass.
/// Contains generated source: caller must explicitly opt in to persistence.
public actor RefactorCheckpointStore {
    private struct SavedCandidate: Codable {
        let path: String
        let data: Data
    }
    private struct Record: Codable {
        var schemaVersion = 1
        let id: UUID
        let root: URL
        let rootDevice: UInt64
        let rootInode: UInt64
        let files: [SourceFileSnapshot]
        let provenance: CandidateProvenance
        var candidates: [SavedCandidate]
    }
    private let directory: URL
    private let limit = 48 * 1024 * 1024
    public init(directory: URL) { self.directory = directory }

    /// Inspects the local record only. Does not validate or open the project,
    /// grant consent, return source bodies, or assert that it can be resumed.
    public func summary(id: UUID) throws -> RefactorCheckpointSummary {
        try Task.checkCancellation()
        let (record, revision) = try loadWithRevision(id)
        return .init(id: record.id, root: record.root, paths: record.files.map(\.relativePath), provenance: record.provenance,
            completedCount: record.candidates.count, candidateBytes: record.candidates.reduce(0) { $0 + $1.data.count }, revision: revision)
    }

    /// Removes only the exact reviewed valid record. No recursive cleanup or
    /// secure-erasure claim. Serialized with this store's writes, not external
    /// processes; hash preflight is not a hostile-filesystem atomic transaction.
    public func delete(id: UUID, expectedRevision: String) throws {
        try Task.checkCancellation()
        let (_, revision) = try loadWithRevision(id)
        guard revision == expectedRevision else { throw ProviderError.invalidConfiguration }
        try Task.checkCancellation()
        try FileManager.default.removeItem(at: directory.appendingPathComponent("\(id).json"))
    }

    public func identifiers() throws -> [UUID] {
        try Task.checkCancellation()
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil,
            options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles]) else { throw ProviderError.invalidConfiguration }
        var ids: [UUID] = []
        while let file = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            guard file.pathExtension == "json", let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { continue }
            guard ids.count < 1000 else { throw ProviderError.invalidConfiguration }
            ids.append(id)
        }
        return ids.sorted { $0.uuidString < $1.uuidString }
    }

    public func create(snapshot: ProjectSnapshot, paths: [String], provenance: CandidateProvenance) throws -> UUID {
        try Task.checkCancellation()
        guard !paths.isEmpty, paths.count <= 20_000, Set(paths).count == paths.count else { throw ProviderError.invalidConfiguration }
        let files = snapshot.files.filter { paths.contains($0.relativePath) }.sorted { $0.relativePath < $1.relativePath }
        guard files.count == paths.count else { throw ProviderError.invalidConfiguration }
        let identity = try rootIdentity(snapshot.root)
        let record = Record(id: UUID(), root: snapshot.root, rootDevice: identity.0, rootInode: identity.1,
            files: files, provenance: provenance, candidates: [])
        try validate(record)
        try write(record)
        return record.id
    }

    public func record(_ candidate: RefactorCandidate, id: UUID) throws {
        try Task.checkCancellation()
        var record = try load(id)
        guard candidate.provenance == record.provenance,
              let file = record.files.first(where: { $0.relativePath == candidate.replacement.relativePath }),
              file.sha256 == candidate.replacement.expectedOriginalSHA256,
              !record.candidates.contains(where: { $0.path == file.relativePath }) else { throw ProviderError.invalidConfiguration }
        record.candidates.append(.init(path: file.relativePath, data: candidate.replacement.replacement))
        try validate(record)
        try write(record)
    }

    public func resume(id: UUID, snapshot: ProjectSnapshot, paths: [String], provenance: CandidateProvenance) throws -> RefactorResumeState {
        try Task.checkCancellation()
        let record = try load(id)
        let identity = try rootIdentity(snapshot.root)
        guard record.root == snapshot.root, identity.0 == record.rootDevice, identity.1 == record.rootInode,
              provenance == record.provenance, paths.sorted() == record.files.map(\.relativePath),
              snapshot.files.filter({ paths.contains($0.relativePath) }).sorted(by: { $0.relativePath < $1.relativePath }) == record.files else {
            throw ProviderError.invalidConfiguration
        }
        // Check live bytes, not merely a caller-provided old scan. No backend is
        // involved; a successful resume still grants no transmission permission.
        for file in record.files {
            try Task.checkCancellation()
            let url = try ChangeValidator.file(root: snapshot.root, relativePath: file.relativePath)
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let bytes = try handle.read(upToCount: 1_048_577) ?? Data()
            guard bytes.count == file.byteCount, FileDigest.sha256(bytes) == file.sha256 else { throw ProviderError.invalidConfiguration }
        }
        let candidates = try record.candidates.map { saved in
            guard let file = record.files.first(where: { $0.relativePath == saved.path }) else { throw ProviderError.invalidConfiguration }
            return RefactorCandidate(replacement: .init(relativePath: saved.path, expectedOriginalSHA256: file.sha256, replacement: saved.data), provenance: record.provenance)
        }
        let completed = Set(record.candidates.map(\.path))
        return .init(candidates: candidates, remainingPaths: record.files.map(\.relativePath).filter { !completed.contains($0) })
    }

    private func load(_ id: UUID) throws -> Record {
        try loadWithRevision(id).0
    }

    private func loadWithRevision(_ id: UUID) throws -> (Record, String) {
        let file = directory.appendingPathComponent("\(id).json")
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw ProviderError.invalidConfiguration }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: limit + 1) ?? Data()
        guard bytes.count <= limit else { throw ProviderError.invalidConfiguration }
        struct Header: Decodable { let schemaVersion: Int }
        let version = try JSONDecoder().decode(Header.self, from: bytes).schemaVersion
        guard version == 1 else { throw StorageError.unsupportedSchema(version) }
        let record = try JSONDecoder().decode(Record.self, from: bytes)
        guard record.id == id else { throw ProviderError.invalidConfiguration }
        try validate(record)
        return (record, FileDigest.sha256(bytes))
    }

    private func validate(_ record: Record) throws {
        guard record.root.isFileURL, !record.files.isEmpty, record.files.count <= 20_000,
              Set(record.files.map(\.relativePath)).count == record.files.count,
              Set(record.candidates.map(\.path)).count == record.candidates.count,
              !record.provenance.modelID.isEmpty, record.provenance.modelID.utf8.count <= 1024,
              !record.provenance.templateVersion.isEmpty, record.provenance.templateVersion.utf8.count <= 256 else { throw ProviderError.invalidConfiguration }
        for file in record.files {
            let path = file.relativePath
            guard !path.isEmpty, path.utf8.count <= 4096, !path.hasPrefix("/"), !path.contains("\0"),
                  path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  (0...1_048_576).contains(file.byteCount), file.sha256.utf8.count == 64,
                  file.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw ProviderError.invalidConfiguration }
        }
        var total = 0
        for candidate in record.candidates {
            guard record.files.contains(where: { $0.relativePath == candidate.path }), !candidate.data.isEmpty,
                  candidate.data.count <= 1_048_576, !candidate.data.contains(0),
                  let text = String(data: candidate.data, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ProviderError.invalidConfiguration }
            total += candidate.data.count
            guard total <= 33_554_432 else { throw ProviderError.invalidConfiguration }
        }
    }

    private func write(_ record: Record) throws {
        let bytes = try JSONEncoder().encode(record)
        guard bytes.count <= limit else { throw ProviderError.invalidConfiguration }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let file = directory.appendingPathComponent("\(record.id).json")
        try bytes.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private func rootIdentity(_ root: URL) throws -> (UInt64, UInt64) {
        let attributes = try FileManager.default.attributesOfItem(atPath: root.path)
        guard root.isFileURL, attributes[.type] as? FileAttributeType == .typeDirectory,
              let device = attributes[.systemNumber] as? UInt64, let inode = attributes[.systemFileNumber] as? UInt64 else { throw ProviderError.invalidConfiguration }
        return (device, inode)
    }
}
