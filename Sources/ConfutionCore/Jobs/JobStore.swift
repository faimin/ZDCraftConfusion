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
        let file = directory.appendingPathComponent("\(record.id).json")
        // A corrupt or newer existing record is never silently replaced.
        if FileManager.default.fileExists(atPath: file.path) {
            _ = try load(id: record.id)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Envelope(record: record)).write(to: file, options: .atomic)
    }

    public func load(id: UUID) throws -> JobRecord {
        let data = try Data(contentsOf: directory.appendingPathComponent("\(id).json"))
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
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            guard file.pathExtension == "json", let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { continue }
            do { records.append(try load(id: id)) }
            catch { diagnostics.append("\(id): \(error.localizedDescription)") }
        }
        return records.sorted { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt }
    }
}
