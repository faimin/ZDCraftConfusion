import Foundation

public struct ProjectPreferences: Codable, Sendable {
    public let schemaVersion: Int
    public let options: ScanOptions
    private let projectBookmark: Data?
    public init(options: ScanOptions, project: URL?) throws {
        _ = try ScanSettings(options: options).exportData()
        schemaVersion = 1; self.options = options
        let access = project?.startAccessingSecurityScopedResource() ?? false
        defer { if access { project?.stopAccessingSecurityScopedResource() } }
        projectBookmark = try project?.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        guard projectBookmark == nil || projectBookmark!.count <= 262_144 else { throw ProviderError.invalidConfiguration }
    }
    public func resolveProject() throws -> URL? {
        guard let projectBookmark else { return nil }
        guard projectBookmark.count <= 262_144 else { throw ProviderError.invalidConfiguration }
        var stale = false
        let url = try URL(resolvingBookmarkData: projectBookmark, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale, url.isFileURL else { throw ProviderError.invalidConfiguration }
        return url
    }
}

public actor ProjectPreferencesStore {
    private let file: URL
    public init(file: URL) { self.file = file }
    public func load() throws -> ProjectPreferences? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let data = try StegoResourceLoader.readRegularFile(from: file, maxBytes: 1_048_576)
        let preferences = try JSONDecoder().decode(ProjectPreferences.self, from: data)
        guard preferences.schemaVersion == 1 else { throw ProviderError.unsupportedSchema }
        _ = try ScanSettings(options: preferences.options).exportData()
        _ = try preferences.resolveProject()
        return preferences
    }
    public func save(options: ScanOptions, project: URL?) throws {
        _ = try load()
        let data = try JSONEncoder().encode(ProjectPreferences(options: options, project: project))
        guard data.count <= 1_048_576 else { throw ProviderError.invalidConfiguration }
        let parent = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
