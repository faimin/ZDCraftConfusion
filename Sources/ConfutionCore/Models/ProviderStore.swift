import Foundation

public actor ProviderStore {
    private struct Envelope: Codable {
        let schemaVersion: Int
        let providers: [ProviderConfiguration]
    }
    private let file: URL

    public init(file: URL) { self.file = file }

    public func load() throws -> [ProviderConfiguration] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let data = try Data(contentsOf: file)
        struct Version: Decodable { let schemaVersion: Int }
        guard try JSONDecoder().decode(Version.self, from: data).schemaVersion == 1 else {
            throw ProviderError.unsupportedSchema
        }
        let providers = try JSONDecoder().decode(Envelope.self, from: data).providers
        try validate(providers)
        return providers
    }

    public func save(_ providers: [ProviderConfiguration]) throws {
        try validate(providers)
        _ = try load() // Never replace corrupt or newer data.
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Envelope(schemaVersion: 1, providers: providers)).write(to: file, options: .atomic)
    }

    private func validate(_ providers: [ProviderConfiguration]) throws {
        guard Set(providers.map(\.id)).count == providers.count else { throw ProviderError.duplicateID }
        for provider in providers { try provider.validate() }
    }
}
