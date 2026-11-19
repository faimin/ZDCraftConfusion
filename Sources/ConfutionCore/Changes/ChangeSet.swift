import Foundation

public struct ChangePreview: Sendable, Identifiable {
    public var id: String { relativePath }
    public let relativePath: String
    public let original: Data
    public let replacement: Data
}

public struct TransactionSummary: Sendable, Identifiable {
    public let id: UUID
    public let root: URL
    public let paths: [String]
}

public struct FileReplacement: Codable, Sendable {
    public let relativePath: String
    public let expectedOriginalSHA256: String
    public let replacement: Data

    public init(relativePath: String, expectedOriginalSHA256: String, replacement: Data) {
        self.relativePath = relativePath
        self.expectedOriginalSHA256 = expectedOriginalSHA256
        self.replacement = replacement
    }
}

public struct ChangeSet: Codable, Sendable, Identifiable {
    public let id: UUID
    public let projectRoot: URL
    public let replacements: [FileReplacement]

    public init(id: UUID = UUID(), projectRoot: URL, replacements: [FileReplacement]) {
        self.id = id
        self.projectRoot = projectRoot
        self.replacements = replacements
    }
}
