import Foundation

/// Frozen, closed local inputs. This is a boundary check, not compiler validation.
struct ObjectiveCSourceManifest: Sendable {
    struct File: Sendable {
        let relativePath: String
        let original: Data
        let sha256: String
        let analysisSource: Data
        let imports: [String]
    }

    let root: URL
    let files: [File]
    private let device: UInt64
    private let inode: UInt64

    init(snapshot: ProjectSnapshot) throws {
        try Task.checkCancellation()
        guard (1...64).contains(snapshot.files.count), snapshot.skippedPaths.isEmpty,
              snapshot.files.contains(where: { $0.relativePath.hasSuffix(".m") }) else { throw SwiftSymbolError.unsupported }
        root = snapshot.root.standardizedFileURL.resolvingSymlinksInPath()
        let identity = try Self.identity(root)
        device = identity.0; inode = identity.1
        var paths: Set<String> = []
        for file in snapshot.files {
            guard Self.safe(file.relativePath), ["h", "m"].contains(URL(fileURLWithPath: file.relativePath).pathExtension),
                  (0...1_048_576).contains(file.byteCount),
                  paths.insert(file.relativePath.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
                throw SwiftSymbolError.unsupported
            }
        }
        let known = Set(snapshot.files.map(\.relativePath))
        var loaded: [File] = []
        var total = 0
        for file in snapshot.files.sorted(by: { $0.relativePath < $1.relativePath }) {
            try Task.checkCancellation()
            guard file.byteCount <= 8 * 1_048_576 - total else { throw SwiftSymbolError.unsupported }
            let data = try StegoResourceLoader.readRegularFile(from: ChangeValidator.file(root: root, relativePath: file.relativePath), maxBytes: 1_048_576)
            guard data.count == file.byteCount, FileDigest.sha256(data) == file.sha256 else { throw ChangeError.conflict(file.relativePath) }
            total += data.count
            let parsed = try Self.parse(data, path: file.relativePath, known: known)
            loaded.append(.init(relativePath: file.relativePath, original: data, sha256: file.sha256,
                                analysisSource: parsed.0, imports: parsed.1))
        }
        let graph = Dictionary(uniqueKeysWithValues: loaded.map { ($0.relativePath, $0.imports) })
        var active: Set<String> = [], visited: Set<String> = []
        func visit(_ path: String) throws {
            try Task.checkCancellation()
            guard !active.contains(path) else { throw SwiftSymbolError.unsupported }
            if visited.contains(path) { return }
            active.insert(path)
            for next in graph[path] ?? [] { try visit(next) }
            active.remove(path); visited.insert(path)
        }
        for file in loaded where file.relativePath.hasSuffix(".m") { try visit(file.relativePath) }
        guard visited.count == loaded.count else { throw SwiftSymbolError.unsupported }
        files = loaded
        try recheck()
    }

    func recheck() throws {
        try Task.checkCancellation()
        let current = try Self.identity(root)
        guard current == (device, inode) else { throw ChangeError.invalidPath(root.path) }
        for file in files {
            try Task.checkCancellation()
            let data = try StegoResourceLoader.readRegularFile(from: ChangeValidator.file(root: root, relativePath: file.relativePath), maxBytes: 1_048_576)
            guard data.count == file.original.count, FileDigest.sha256(data) == file.sha256 else { throw ChangeError.conflict(file.relativePath) }
        }
        guard try Self.identity(root) == (device, inode) else { throw ChangeError.invalidPath(root.path) }
    }

    func sources(overlaying candidates: [RefactorCandidate]) throws -> [String: Data] {
        guard !candidates.isEmpty, candidates.count <= files.count else { throw SwiftSymbolError.unsupported }
        let known = Set(files.map(\.relativePath))
        var result = Dictionary(uniqueKeysWithValues: files.map { ($0.relativePath, $0.original) })
        var seen: Set<String> = []
        for candidate in candidates {
            let replacement = candidate.replacement
            guard seen.insert(replacement.relativePath).inserted,
                  let file = files.first(where: { $0.relativePath == replacement.relativePath }),
                  replacement.expectedOriginalSHA256 == file.sha256,
                  replacement.replacement.count <= 1_048_576 else { throw SwiftSymbolError.unsupported }
            let parsed = try Self.parse(replacement.replacement, path: file.relativePath, known: known)
            guard parsed.1 == file.imports else { throw SwiftSymbolError.unsupported }
            result[file.relativePath] = replacement.replacement
        }
        guard result.values.reduce(0, { $0 + $1.count }) <= 8 * 1_048_576 else { throw SwiftSymbolError.unsupported }
        return result
    }

    private static func identity(_ root: URL) throws -> (UInt64, UInt64) {
        guard root.resolvingSymlinksInPath() == root else { throw ChangeError.invalidPath(root.path) }
        let attributes = try FileManager.default.attributesOfItem(atPath: root.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else { throw ChangeError.invalidPath(root.path) }
        return (device.uint64Value, inode.uint64Value)
    }

    private static func safe(_ path: String) -> Bool {
        !path.isEmpty && path.utf8.count <= 512 && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { part in
            !part.isEmpty && part != "." && part != ".." && part.utf8.allSatisfy {
                $0 == 95 || $0 == 45 || $0 == 46 || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
            }
        }
    }

    private static func parse(_ data: Data, path: String, known: Set<String>) throws -> (Data, [String]) {
        guard let text = String(data: data, encoding: .utf8), !data.contains(0),
              !text.contains("\\"), !text.contains("%:"), !text.contains("??"), !text.contains("/*"), !text.contains("*/"),
              text.range(of: "@[ \\t\\r\\n]*import\\b", options: .regularExpression) == nil else {
            throw SwiftSymbolError.unsupported
        }
        var analysis = data
        var imports: [String] = []
        var offset = 0
        for line in text.components(separatedBy: "\n") {
            try Task.checkCancellation()
            if line.contains("#") {
                let prefix = "#import \""
                guard line.hasPrefix(prefix), line.hasSuffix("\"") else { throw SwiftSymbolError.unsupported }
                let name = String(line.dropFirst(prefix.count).dropLast())
                guard safe(name), name.hasSuffix(".h") else { throw SwiftSymbolError.unsupported }
                let parent = path.split(separator: "/").dropLast().joined(separator: "/")
                let resolved = parent.isEmpty ? name : parent + "/" + name
                guard known.contains(resolved) else { throw SwiftSymbolError.unsupported }
                imports.append(resolved)
                analysis.replaceSubrange(offset..<(offset + line.utf8.count), with: repeatElement(UInt8(32), count: line.utf8.count))
            }
            offset += line.utf8.count + 1
        }
        return (analysis, imports)
    }
}
