import Foundation

public enum SourceTextDiffResult: Sendable, Equatable {
    case text(String), binary, unchanged
}

/// Linear-space full-file unified preview. The differing middle is shown as
/// deletion/insertion, not a minimal edit script. No executable diff drivers.
public enum SourceTextDiff {
    public static func render(original: Data, target: Data, maxInputBytes: Int = 1_048_576,
                              maxOutputBytes: Int = 4_194_304) throws -> SourceTextDiffResult {
        try Task.checkCancellation()
        guard maxInputBytes > 0, maxOutputBytes > 0,
              original.count <= maxInputBytes, target.count <= maxInputBytes else { throw GitStatusError.limitExceeded }
        guard !original.contains(0), !target.contains(0), String(data: original, encoding: .utf8) != nil,
              String(data: target, encoding: .utf8) != nil else { return .binary }
        if original == target { return .unchanged }
        func lines(_ data: Data) -> [Data] {
            guard !data.isEmpty else { return [] }
            var result = data.split(separator: 10, omittingEmptySubsequences: false).map { Data($0) }
            if data.last == 10 { result.removeLast() }
            return result
        }
        let old = lines(original), new = lines(target)
        func same(_ i: Int, _ j: Int) -> Bool {
            old[i] == new[j] && (i < old.count - 1 || original.last == 10) == (j < new.count - 1 || target.last == 10)
        }
        var prefix = 0
        while prefix < min(old.count, new.count), same(prefix, prefix) { prefix += 1 }
        var suffix = 0
        while suffix < min(old.count, new.count) - prefix, same(old.count - 1 - suffix, new.count - 1 - suffix) { suffix += 1 }
        var output = Data()
        func append(_ bytes: Data) throws {
            try Task.checkCancellation()
            guard bytes.count <= maxOutputBytes - output.count else { throw GitStatusError.limitExceeded }
            output.append(bytes)
        }
        try append(Data("@@ -\(old.isEmpty ? 0 : 1),\(old.count) +\(new.isEmpty ? 0 : 1),\(new.count) @@\n".utf8))
        func line(_ bytes: Data, marker: UInt8, terminated: Bool) throws {
            try append(Data([marker]))
            try append(bytes)
            try append(Data([10]))
            if !terminated { try append(Data("\\ No newline at end of file\n".utf8)) }
        }
        for i in 0..<prefix { try line(old[i], marker: 32, terminated: i < old.count - 1 || original.last == 10) }
        for i in prefix..<(old.count - suffix) { try line(old[i], marker: 45, terminated: i < old.count - 1 || original.last == 10) }
        for i in prefix..<(new.count - suffix) { try line(new[i], marker: 43, terminated: i < new.count - 1 || target.last == 10) }
        for i in (old.count - suffix)..<old.count { try line(old[i], marker: 32, terminated: i < old.count - 1 || original.last == 10) }
        return .text(String(decoding: output, as: UTF8.self))
    }
}
