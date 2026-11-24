import Foundation

public enum StorageError: Error, LocalizedError, Sendable {
    case unsupportedSchema(Int)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version): "不支持的数据版本：\(version)"
        }
    }
}

public actor JobStore {
    private struct Envelope: Codable {
        var schemaVersion = 1
        let record: JobRecord
    }

    private struct Header: Decodable {
        let schemaVersion: Int
    }

    private let directory: URL
    public private(set) var diagnostics: [String] = []

    public init(directory: URL) {
        self.directory = directory
    }

    public func save(_ record: JobRecord) throws {
        try Task.checkCancellation()
        let file = directory.appendingPathComponent("\(record.id).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Envelope(record: record))
        guard data.count <= 1_048_576 else { throw CocoaError(.fileWriteOutOfSpace) }
        // A corrupt or newer existing record is never silently replaced.
        if FileManager.default.fileExists(atPath: file.path) {
            _ = try load(id: record.id)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    public func load(id: UUID) throws -> JobRecord {
        try Task.checkCancellation()
        let data = try StegoResourceLoader.readRegularFile(from: directory.appendingPathComponent("\(id).json"), maxBytes: 1_048_576)
        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: data)
        guard header.schemaVersion == 1 else { throw StorageError.unsupportedSchema(header.schemaVersion) }
        let record = try decoder.decode(Envelope.self, from: data).record
        guard record.id == id else { throw CocoaError(.fileReadCorruptFile) }
        return record
    }

    public func history() throws -> [JobRecord] {
        diagnostics = []
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        var records: [JobRecord] = []
        guard let iterator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil, options: [.skipsSubdirectoryDescendants]) else { throw CocoaError(.fileReadUnknown) }
        var candidates = 0
        for case let file as URL in iterator {
            try Task.checkCancellation()
            guard file.pathExtension == "json", let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { continue }
            candidates += 1
            guard candidates <= 1000 else { throw CocoaError(.fileReadTooLarge) }
            do { records.append(try load(id: id)) }
            catch is CancellationError { throw CancellationError() }
            catch { diagnostics.append("\(id): 记录损坏、版本不支持或不可读取。") }
        }
        return records.sorted { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt }
    }
}
