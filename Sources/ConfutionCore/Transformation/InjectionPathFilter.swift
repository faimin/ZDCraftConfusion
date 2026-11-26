import Foundation

/// Restricted, root-relative globs. No filesystem access or regular expressions.
struct InjectionPathFilter {
    let includes: [[String]]
    let excludes: [[String]]
    private var remainingCells = 4_000_000

    init(including: [String], excluding: [String]) throws {
        guard including.count <= 64, excluding.count <= 64 - including.count else {
            throw SwiftInjectionError.unsupportedInput
        }
        func parse(_ patterns: [String]) throws -> [[String]] {
            try patterns.map { pattern in
                let parts = pattern.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                guard !pattern.isEmpty, pattern.utf8.count <= 256,
                      !pattern.unicodeScalars.contains(where: { "\\[]{}\0\n\r".unicodeScalars.contains($0) }),
                      parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && ($0 == "**" || !$0.contains("**")) }) else {
                    throw SwiftInjectionError.unsupportedInput
                }
                return parts
            }
        }
        includes = try parse(including)
        excludes = try parse(excluding)
    }

    mutating func accepts(_ path: String) throws -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        var included = includes.isEmpty
        for pattern in includes {
            if try matches(pattern, parts) { included = true; break }
        }
        guard included else { return false }
        for pattern in excludes {
            if try matches(pattern, parts) { return false }
        }
        return true
    }

    private mutating func charge(_ cells: Int) throws {
        guard cells <= remainingCells else { throw SwiftInjectionError.unsupportedInput }
        remainingCells -= cells
    }

    private mutating func matches(_ pattern: [String], _ path: [String]) throws -> Bool {
        try charge((pattern.count + 1) * (path.count + 1))
        var row = [Bool](repeating: false, count: path.count + 1)
        row[0] = true
        for component in pattern {
            var next = [Bool](repeating: false, count: row.count)
            if component == "**" {
                next[0] = row[0]
                for index in path.indices { next[index + 1] = row[index + 1] || next[index] }
            } else {
                for index in path.indices where row[index] {
                    next[index + 1] = try componentMatches(component, path[index])
                }
            }
            row = next
        }
        return row[path.count]
    }

    private mutating func componentMatches(_ pattern: String, _ text: String) throws -> Bool {
        let tokens = Array(pattern), characters = Array(text)
        try charge((tokens.count + 1) * (characters.count + 1))
        var row = [Bool](repeating: false, count: characters.count + 1)
        row[0] = true
        for token in tokens {
            var next = [Bool](repeating: false, count: row.count)
            if token == "*" { next[0] = row[0] }
            for index in characters.indices {
                next[index + 1] = token == "*" ? row[index + 1] || next[index] : row[index] && (token == "?" || token == characters[index])
            }
            row = next
        }
        return row[characters.count]
    }
}
