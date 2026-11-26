import Foundation

/// Self-contained Objective-C only. Inserts unreachable, side-effect-free blocks
/// at compiler-provided method-body offsets; never guesses braces from text.
public actor ObjectiveCBodyInjection {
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
        guard source.count <= 1_000_000, (1...16).contains(complexity), relativePath.hasSuffix(".m"),
              !relativePath.hasPrefix("/"), !relativePath.contains("\0"),
              !relativePath.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
              let text = String(data: source, encoding: .utf8) else { throw SwiftInjectionError.unsupportedInput }
        let marker = "ConfutionOCBodyInjected_"
        guard !text.contains(marker) else { throw SwiftInjectionError.alreadyInjected }
        let hash = FileDigest.sha256(source)
        let provenance = CandidateProvenance(providerID: UUID(uuidString: "E9B378F4-F239-44F4-B8BD-7BA4EB181B78")!,
            modelID: "local-oc-body-injection", templateVersion: "unreachable-block-v1:seed=\(seed):complexity=\(complexity)")
        let original = RefactorCandidate(replacement: .init(relativePath: relativePath, expectedOriginalSHA256: hash, replacement: source), provenance: provenance)
        let validator = ObjectiveCSyntaxValidator()
        guard try await validator.validate(original).status == .passed else { throw SwiftInjectionError.invalidSyntax }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionOCBody-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Source.m")
        try source.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let parsed = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["clang", "-x", "objective-c", "-fsyntax-only", "-Xclang", "-ast-dump=json", file.path],
            directory: directory, environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path],
            maxOutputBytes: 16 * 1_048_576, timeout: .seconds(30))
        guard parsed.exitCode == 0, let tree = try JSONSerialization.jsonObject(with: parsed.output) as? [String: Any] else { throw SwiftInjectionError.invalidSyntax }
        let bytes = Array(source)
        var offsets: Set<Int> = []
        func visit(_ node: [String: Any]) throws {
            try Task.checkCancellation()
            let children = node["inner"] as? [[String: Any]] ?? []
            if node["kind"] as? String == "ObjCMethodDecl", node["isImplicit"] as? Bool != true,
               let name = node["name"] as? String, filter.accepts(name) {
                for body in children where body["kind"] as? String == "CompoundStmt" {
                    guard let range = body["range"] as? [String: Any],
                          let begin = range["begin"] as? [String: Any], let end = range["end"] as? [String: Any],
                          begin["spellingLoc"] == nil, begin["expansionLoc"] == nil,
                          let start = begin["offset"] as? Int, let finish = end["offset"] as? Int,
                          start >= 0, finish > start, finish < bytes.count, bytes[start] == 123, bytes[finish] == 125 else { throw SwiftInjectionError.unsupportedInput }
                    offsets.insert(start + 1)
                    guard offsets.count <= 100 else { throw SwiftInjectionError.unsupportedInput }
                }
            }
            for child in children { try visit(child) }
        }
        try visit(tree)
        guard !offsets.isEmpty else { throw SwiftInjectionError.unsupportedInput }
        var replacement = Data(bytes)
        for offset in offsets.sorted(by: >) {
            var insertion = "\nif (0) {"
            for index in 0..<complexity {
                let name = "\(marker)\(hash.prefix(12))_\(offset)_\(index)"
                insertion += " unsigned long \(name) = \((seed &+ UInt64(index)) % 10000)UL; (void)(\(name) + \(index + 1)UL);"
            }
            insertion += " }\n"
            guard replacement.count + insertion.utf8.count <= 1_048_576 else { throw CandidateError.outputLimit }
            replacement.insert(contentsOf: insertion.utf8, at: offset)
        }
        let candidate = RefactorCandidate(replacement: .init(relativePath: relativePath, expectedOriginalSHA256: hash, replacement: replacement), provenance: provenance)
        guard try await validator.validate(candidate).status == .passed else { throw SwiftInjectionError.invalidSyntax }
        return candidate
    }
}
