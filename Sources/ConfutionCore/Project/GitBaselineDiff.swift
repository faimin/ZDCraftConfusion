import Foundation

public struct GitBaselineEntry: Sendable, Identifiable {
    public var id: String { path }
    public let path: String
    public let change: String
    public let originalMode: String
    public let targetMode: String
    public let originalObjectID: String
    public let targetObjectID: String
    public var canReadTargetBlob: Bool { ["100644", "100755"].contains(targetMode) && change != "D" }
}

/// Raw, no-renames tree diff. Renames intentionally appear as deletion/addition;
/// no textconv/external diff/content conversion is needed to discover paths.
public enum GitBaselineDiff {
    public static func parse(_ data: Data, maxEntries: Int = 20_000) throws -> [GitBaselineEntry] {
        guard maxEntries > 0, data.count <= 16_777_216 else { throw GitStatusError.limitExceeded }
        if data.isEmpty { return [] }
        guard data.last == 0 else { throw GitStatusError.malformed }
        let records = data.split(separator: 0, omittingEmptySubsequences: false)
        guard records.count % 2 == 1 else { throw GitStatusError.malformed }
        var entries: [GitBaselineEntry] = []
        for offset in stride(from: 0, to: records.count - 1, by: 2) {
            guard entries.count < maxEntries else { throw GitStatusError.limitExceeded }
            guard let header = String(data: records[offset], encoding: .utf8), header.hasPrefix(":"),
                  let path = String(data: records[offset + 1], encoding: .utf8), !path.isEmpty, path.utf8.count <= 4096,
                  !path.hasPrefix("/"), path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw GitStatusError.malformed }
            let fields = header.dropFirst().split(separator: " ", omittingEmptySubsequences: false)
            let modes = ["000000", "100644", "100755", "120000", "160000"]
            guard fields.count == 5, modes.contains(String(fields[0])), modes.contains(String(fields[1])),
                  ["A", "D", "M", "T"].contains(String(fields[4])), fields[2].count == fields[3].count,
                  [40, 64].contains(fields[2].count), fields[2].utf8.allSatisfy(hex), fields[3].utf8.allSatisfy(hex) else { throw GitStatusError.malformed }
            entries.append(.init(path: path, change: String(fields[4]), originalMode: String(fields[0]), targetMode: String(fields[1]),
                originalObjectID: String(fields[2]), targetObjectID: String(fields[3])))
        }
        guard Set(entries.map(\.path)).count == entries.count else { throw GitStatusError.malformed }
        return entries
    }

    private static func hex(_ byte: UInt8) -> Bool { (48...57).contains(byte) || (97...102).contains(byte) }
}
