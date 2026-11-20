import Foundation

public struct LocalModelConfiguration: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let name: String
    private let modelBookmark: Data
    private let executableBookmark: Data

    public init(id: UUID = UUID(), name: String, model: URL, executable: URL) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf8.count <= 256,
              model.isFileURL, executable.isFileURL else { throw ProviderError.invalidConfiguration }
        self.id = id
        self.name = name
        modelBookmark = try model.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
        executableBookmark = try executable.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    public func resolve() throws -> (model: URL, executable: URL) {
        try validate()
        var modelStale = false
        var runtimeStale = false
        let model = try URL(resolvingBookmarkData: modelBookmark, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &modelStale)
        let runtime = try URL(resolvingBookmarkData: executableBookmark, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &runtimeStale)
        guard !modelStale, !runtimeStale, model.isFileURL, runtime.isFileURL else { throw ProviderError.invalidConfiguration }
        return (model, runtime)
    }

    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf8.count <= 256,
              !modelBookmark.isEmpty, !executableBookmark.isEmpty,
              modelBookmark.count <= 262_144, executableBookmark.count <= 262_144 else { throw ProviderError.invalidConfiguration }
    }
}

public actor LocalModelStore {
    private struct Envelope: Codable { let schemaVersion: Int; let models: [LocalModelConfiguration] }
    private let file: URL
    public init(file: URL) { self.file = file }

    public func load() throws -> [LocalModelConfiguration] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 4_194_305) ?? Data()
        guard data.count <= 4_194_304 else { throw ProviderError.invalidConfiguration }
        let decoded = try JSONDecoder().decode(Envelope.self, from: data)
        guard decoded.schemaVersion == 1 else { throw ProviderError.unsupportedSchema }
        try validate(decoded.models)
        return decoded.models
    }

    public func save(_ models: [LocalModelConfiguration]) throws {
        try validate(models)
        _ = try load()
        let data = try JSONEncoder().encode(Envelope(schemaVersion: 1, models: models))
        guard data.count <= 4_194_304 else { throw ProviderError.invalidConfiguration }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private func validate(_ models: [LocalModelConfiguration]) throws {
        guard models.count <= 100, Set(models.map(\.id)).count == models.count else { throw ProviderError.invalidConfiguration }
        for model in models { try model.validate() }
    }
}
