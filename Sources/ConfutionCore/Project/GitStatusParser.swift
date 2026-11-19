import Foundation

public struct GitStatusEntry: Sendable, Identifiable, Equatable {
    public var id: String { path }
    public let indexStatus: String
    public let worktreeStatus: String
    public let path: String
    public let originalPath: String?
    public var isConflicted: Bool {
        ["DD", "AU", "UD", "UA", "DU", "AA", "UU"].contains(indexStatus + worktreeStatus)
    }
    public var isDeleted: Bool { indexStatus == "D" || worktreeStatus == "D" }
}

public enum GitStatusError: Error, Sendable { case malformed, limitExceeded }

public enum GitStatusParser {
    public static func parsePorcelainV1(_ data: Data, maxEntries: Int = 20_000) throws -> [GitStatusEntry] {
        guard data.count <= 16_777_216, maxEntries > 0 else { throw GitStatusError.limitExceeded }
        if data.isEmpty { return [] }
        guard data.last == 0 else { throw GitStatusError.malformed }
        let records = data.split(separator: 0, omittingEmptySubsequences: false)
        var index = 0
        var entries: [GitStatusEntry] = []
        func path(_ bytes: Data.SubSequence) throws -> String {
            guard !bytes.isEmpty, bytes.count <= 16_384, let text = String(data: bytes, encoding: .utf8),
                  !text.hasPrefix("/"), !text.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { throw GitStatusError.malformed }
            return text
        }
        let allowed = Set(" MADRCUT?!".utf8)
        while index < records.count - 1 {
            guard entries.count < maxEntries else { throw GitStatusError.limitExceeded }
            let record = records[index]
            guard record.count >= 4 else { throw GitStatusError.malformed }
            let prefix = Array(record.prefix(3))
            guard prefix[2] == 32, allowed.contains(prefix[0]), allowed.contains(prefix[1]),
                  prefix[0] != 32 || prefix[1] != 32 else { throw GitStatusError.malformed }
            let x = String(UnicodeScalar(prefix[0])), y = String(UnicodeScalar(prefix[1]))
            if x == "?" || y == "?" { guard x == "?", y == "?" else { throw GitStatusError.malformed } }
            if x == "!" || y == "!" { guard x == "!", y == "!" else { throw GitStatusError.malformed } }
            let destination = try path(record.dropFirst(3))
            index += 1
            var original: String?
            if [x, y].contains("R") || [x, y].contains("C") {
                guard index < records.count - 1 else { throw GitStatusError.malformed }
                original = try path(records[index])
                index += 1
            }
            entries.append(.init(indexStatus: x, worktreeStatus: y, path: destination, originalPath: original))
        }
        return entries
    }
}
