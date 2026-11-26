import Foundation

/// Selects a reproducible percentage of eligible paths, not a probability per invocation.
/// Plans contain no write permissions. Every selected file still requires independent review.
public enum SwiftInjectionPlan {
    public static func select(paths: [String], percent: Int, seed: UInt64,
                               excludingPrefixes: [String] = [], includeObjectiveC: Bool = false,
                               includingPatterns: [String] = [], excludingPatterns: [String] = []) throws -> [String] {
        guard paths.count <= 20_000, (0...100).contains(percent), excludingPrefixes.count <= 100,
              excludingPrefixes.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 4096 }),
              paths.allSatisfy({ path in
                  !path.hasPrefix("/") && !path.contains("\0") && path.utf8.count <= 4096 &&
                  path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
              }) else { throw SwiftInjectionError.unsupportedInput }
        var filter = try InjectionPathFilter(including: includingPatterns, excluding: excludingPatterns)
        var eligible: [String] = []
        for path in Set(paths).sorted() {
            guard path.hasSuffix(".swift") || (includeObjectiveC && path.hasSuffix(".m")),
                  !excludingPrefixes.contains(where: { path.hasPrefix($0) }) else { continue }
            if try filter.accepts(path) { eligible.append(path) }
        }
        let scored: [(path: String, digest: String)] = eligible.map { path in
            (path: path, digest: FileDigest.sha256(Data("\(seed):\(path)".utf8)))
        }
        let ranked = scored.sorted { left, right in
            left.digest == right.digest ? left.path < right.path : left.digest < right.digest
        }
        // Round up so a nonzero ratio on a small selection is not silently a no-op.
        let count = (ranked.count * percent + 99) / 100
        return ranked.prefix(count).map { $0.path }.sorted()
    }
}
