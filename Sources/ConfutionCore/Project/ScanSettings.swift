import Foundation

/// Portable non-secret scan configuration. Contains no project paths, bookmarks,
/// credentials, source bytes or transmission approvals.
public struct ScanSettings: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public var options: ScanOptions

    public init(options: ScanOptions = .init()) {
        schemaVersion = 1
        self.options = options
    }

    public func validate() throws {
        guard schemaVersion == 1 else { throw ProviderError.unsupportedSchema }
        guard (1...20_000).contains(options.maxFiles),
              (1...10_485_760).contains(options.maxFileBytes),
              !options.extensions.isEmpty, options.extensions.count <= 64,
              options.excludedDirectoryNames.count <= 256 else { throw ScanError.invalidLimits }
        for item in options.extensions {
            guard !item.isEmpty, item.utf8.count <= 32,
                  item.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }),
                  item == item.lowercased() else { throw ScanError.invalidLimits }
        }
        for item in options.excludedDirectoryNames {
            guard !item.isEmpty, item != ".", item != "..", item.utf8.count <= 255,
                  !item.contains("/"), !item.contains("\\"),
                  !item.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw ScanError.invalidLimits
            }
        }
    }

    public func exportData() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= 65_536 else { throw ScanError.invalidLimits }
        return data
    }

    public static func importData(_ data: Data) throws -> ScanSettings {
        guard data.count <= 65_536 else { throw ScanError.invalidLimits }
        let settings = try JSONDecoder().decode(Self.self, from: data)
        try settings.validate()
        return settings
    }
}
