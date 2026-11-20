import Foundation

/// Content recognition only: never resolves caches, invokes filters or fetches.
public enum GitLFSPointer: Sendable, Equatable {
    case notPointer
    case pointer(sha256: String, size: UInt64)
    case unsupportedPointer

    public static func inspect(_ data: Data) -> GitLFSPointer {
        let signature = Data("version https://git-lfs.github.com/spec/".utf8)
        let legacy = Data("version https://hawser.github.com/spec/".utf8)
        guard data.starts(with: signature) || data.starts(with: legacy) else { return .notPointer }
        guard data.count < 1024, data.last == 10, let text = String(data: data, encoding: .utf8) else { return .unsupportedPointer }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count == 4, lines[0] == "version https://git-lfs.github.com/spec/v1",
              lines[1].hasPrefix("oid sha256:"), lines[2].hasPrefix("size "), lines[3].isEmpty else { return .unsupportedPointer }
        let hash = String(lines[1].dropFirst("oid sha256:".count))
        let sizeText = lines[2].dropFirst("size ".count)
        guard hash.utf8.count == 64, hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let size = UInt64(sizeText), String(size) == sizeText else { return .unsupportedPointer }
        return .pointer(sha256: hash, size: size)
    }
}
