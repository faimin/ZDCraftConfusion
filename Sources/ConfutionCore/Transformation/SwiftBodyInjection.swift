import Foundation

/// Compiler-located explicit-return function body insertion. Implicit-return
/// bodies are refused: adding a declaration can change return inference.
public actor SwiftBodyInjection {
    public init() {}
    public func generate(snapshot: ProjectSnapshot, path: String, seed: UInt64, complexity: Int,
                         includingSymbols: [String] = [], excludingSymbols: [String] = []) async throws -> RefactorCandidate {
        guard let file = snapshot.files.first(where: { $0.relativePath == path }) else { throw SwiftInjectionError.unsupportedInput }
        let url = try ChangeValidator.file(root: snapshot.root, relativePath: path)
        let data = try StegoResourceLoader.readRegularFile(from: url, maxBytes: 1_000_000)
        guard FileDigest.sha256(data) == file.sha256 else { throw ChangeError.conflict(path) }
        return try await generate(source: data, relativePath: path, seed: seed, complexity: complexity,
                                  includingSymbols: includingSymbols, excludingSymbols: excludingSymbols)
    }
    public func generate(source: Data, relativePath: String, seed: UInt64, complexity: Int,
                         includingSymbols: [String] = [], excludingSymbols: [String] = []) async throws -> RefactorCandidate {
        try Task.checkCancellation()
        let filter = try InjectionSymbolFilter(including: includingSymbols, excluding: excludingSymbols)
        guard source.count <= 1_000_000, relativePath.hasSuffix(".swift"), (1...16).contains(complexity),
              !relativePath.hasPrefix("/"), !relativePath.contains("\0"),
              !relativePath.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
              let text = String(data: source, encoding: .utf8),
              !["import", "@", "#", "macro", "ConfutionBodyInjected_"].contains(where: text.contains) else { throw SwiftInjectionError.unsupportedInput }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionBody-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Source.swift")
        try source.write(to: file); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let parsed = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["swiftc", "-frontend", "-dump-parse", "-dump-ast-format", "json", file.path], directory: directory,
            environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path],
            maxOutputBytes: 8 * 1_048_576, timeout: .seconds(15))
        guard parsed.exitCode == 0, let tree = try JSONSerialization.jsonObject(with: parsed.output) as? [String: Any] else { throw SwiftInjectionError.invalidSyntax }
        var offsets: [Int] = []
        func visit(_ value: Any) throws {
            try Task.checkCancellation()
            if let node = value as? [String: Any] {
                if node["_kind"] as? String == "func_decl",
                   let name = node["name"] as? [String: Any], let base = name["base_name"] as? [String: Any],
                   let spelling = base["name"] as? String, filter.accepts(spelling),
                   let body = node["body"] as? [String: Any],
                   let elements = body["elements"] as? [[String: Any]], elements.first?["_kind"] as? String == "return_stmt",
                   let range = body["range"] as? [String: Any], let start = range["start"] as? Int,
                   start >= 0, start < source.count, source[start] == 123 { offsets.append(start + 1) }
                for child in node.values { try visit(child) }
            } else if let array = value as? [Any] { for child in array { try visit(child) } }
        }
        try visit(tree)
        guard !offsets.isEmpty, offsets.count <= 100 else { throw SwiftInjectionError.unsupportedInput }
        let hash = FileDigest.sha256(source)
        var replacement = source
        for offset in Set(offsets).sorted(by: >) {
            var insertion = "\n"
            for index in 0..<complexity {
                insertion += "func ConfutionBodyInjected_\(hash.prefix(12))_\(offset)_\(index)() { let value = \((seed &+ UInt64(index)) % 10000); _ = value &+ 1 }\n"
            }
            guard replacement.count + insertion.utf8.count <= 1_048_576 else { throw CandidateError.outputLimit }
            replacement.insert(contentsOf: insertion.utf8, at: offset)
        }
        let candidate = RefactorCandidate(replacement: .init(relativePath: relativePath, expectedOriginalSHA256: hash, replacement: replacement),
            provenance: .init(providerID: UUID(uuidString: "2DCEEA04-5909-405C-BB70-4B44615DC70B")!, modelID: "local-swift-body-injection", templateVersion: "explicit-return-v1:seed=\(seed)"))
        guard try await SwiftTypecheckValidator().validate(candidate).status == .passed else { throw SwiftInjectionError.invalidSyntax }
        return candidate
    }
}
