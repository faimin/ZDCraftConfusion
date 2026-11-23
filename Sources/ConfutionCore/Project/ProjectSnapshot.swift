import Foundation
import CryptoKit

public struct SourceFileSnapshot: Codable, Sendable, Equatable, Identifiable {
    public var id: String { relativePath }
    public let relativePath: String
    public let byteCount: Int
    public let sha256: String
}

public struct ProjectSnapshot: Codable, Sendable, Equatable {
    public let root: URL
    public let files: [SourceFileSnapshot]
    public let skippedPaths: [String]

    public init(root: URL, files: [SourceFileSnapshot], skippedPaths: [String]) {
        self.root = root
        self.files = files
        self.skippedPaths = skippedPaths
    }
}

public struct ScanOptions: Codable, Sendable, Equatable {
    public var extensions: Set<String> = ["swift", "m", "mm", "h", "dart"]
    public var excludedDirectoryNames: Set<String> = [".git", "Pods", "build", "DerivedData"]
    public var maxFiles = 20_000
    public var maxFileBytes = 10 * 1024 * 1024
    public init() {}
}

public enum FileDigest {
    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
