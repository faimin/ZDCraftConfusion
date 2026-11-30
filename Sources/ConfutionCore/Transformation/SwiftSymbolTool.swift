import Foundation

public enum SwiftSymbolKind: String, Codable, Sendable { case classes, methods }
public enum SwiftSymbolError: Error, Sendable { case unsupported, invalidMapping, ambiguousReference, compilerFailure }

public struct SwiftSymbolMapping: Codable, Sendable {
    public struct Entry: Codable, Sendable {
        public let usr: String
        public let original: String
        public let replacement: String
    }
    public let schemaVersion: Int
    public let kind: SwiftSymbolKind
    public let scopeSHA256: String
    public let entries: [Entry]
    public func json() throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}

public struct SwiftSymbolResult: Sendable {
    public let mapping: SwiftSymbolMapping
    public let candidates: [RefactorCandidate]
}

/// Compiler-resolved edits for a deliberately restricted standalone Swift module.
/// Unaccounted-for lexical references block the transformation, never guessed.
public actor SwiftSymbolTool {
    public init() {}
    private struct Token { let text: String; let start: Int; let end: Int }
    private struct Declaration { let usr: String; let name: String; let file: Int; let offset: Int }

    public func generate(snapshot: ProjectSnapshot, kind: SwiftSymbolKind, prefix: String,
                         mappingJSON: String? = nil) async throws -> SwiftSymbolResult {
        try await SyntaxProcessPermit.shared.acquire()
        do {
            let result = try await perform(snapshot: snapshot, kind: kind, prefix: prefix, mappingJSON: mappingJSON)
            await SyntaxProcessPermit.shared.release()
            return result
        } catch {
            await SyntaxProcessPermit.shared.release()
            throw error
        }
    }

    private func perform(snapshot: ProjectSnapshot, kind: SwiftSymbolKind, prefix: String, mappingJSON: String?) async throws -> SwiftSymbolResult {
        try Task.checkCancellation()
        guard (1...32).contains(snapshot.files.count), identifier(prefix), prefix.utf8.count <= 48 else { throw SwiftSymbolError.unsupported }
        let root = snapshot.root.standardizedFileURL.resolvingSymlinksInPath()
        let files = snapshot.files.sorted { $0.relativePath < $1.relativePath }
        var seen: Set<String> = [], sources: [Data] = [], tokens: [[Token]] = []
        var stringWords: Set<String> = []
        var total = 0
        for file in files {
            guard file.relativePath.hasSuffix(".swift"), seen.insert(file.relativePath.precomposedStringWithCanonicalMapping.lowercased()).inserted else { throw SwiftSymbolError.unsupported }
            let data = try StegoResourceLoader.readRegularFile(from: ChangeValidator.file(root: root, relativePath: file.relativePath), maxBytes: 1_048_576)
            guard FileDigest.sha256(data) == file.sha256 else { throw ChangeError.conflict(file.relativePath) }
            guard data.count <= 4 * 1_048_576 - total else { throw CandidateError.outputLimit }
            total += data.count
            let lexical = try lex(data, stringWords: &stringWords)
            let imports = try leadingSystemImports(data, lexical)
            let prohibited: Set<String> = ["import", "macro", "protocol", "override", "dynamic", "public", "open", "objc", "extension", "typealias"]
            guard !lexical.dropFirst(imports).contains(where: { prohibited.contains($0.text) }),
                  !lexical.contains(where: { Self.runtimeLookups.contains($0.text) }) else { throw SwiftSymbolError.unsupported }
            sources.append(data); tokens.append(lexical)
        }
        let scopeHash = FileDigest.sha256(Data(files.map { "\($0.relativePath.utf8.count):\($0.relativePath):\($0.sha256)" }.joined(separator: "\n").utf8))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionSymbols-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let env = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path]
        let xcrun = URL(fileURLWithPath: "/usr/bin/xcrun")
        let sdkResult = try await OwnedProcessRunner.run(executable: xcrun, arguments: ["--sdk", "macosx", "--show-sdk-path"], directory: directory, environment: env, maxOutputBytes: 16_384)
        guard sdkResult.exitCode == 0, let sdk = String(data: sdkResult.output, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), sdk.hasPrefix("/"), !sdk.contains("\n") else { throw SwiftSymbolError.compilerFailure }
        var paths: [String] = []
        for (index, data) in sources.enumerated() {
            let url = directory.appendingPathComponent("Source\(index).swift")
            try data.write(to: url); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            paths.append(url.path)
        }
        let common = ["-parse-as-library", "-module-name", "ConfutionSymbols", "-sdk", sdk, "-module-cache-path", directory.appendingPathComponent("ModuleCache").path]
        // One primary source per dump gives each AST a single byte-offset coordinate system.
        var trees: [[String: Any]] = []
        for index in paths.indices {
            try Task.checkCancellation()
            let other = paths.indices.filter { $0 != index }.map { paths[$0] }
            let result = try await OwnedProcessRunner.run(executable: xcrun,
                arguments: ["swiftc", "-frontend", "-dump-ast", "-dump-ast-format", "json"] + common + ["-primary-file", paths[index]] + other,
                directory: directory, environment: env, maxOutputBytes: 16 * 1_048_576, timeout: .seconds(60))
            guard result.exitCode == 0, let tree = try JSONSerialization.jsonObject(with: result.output) as? [String: Any], tree["_kind"] as? String == "source_file" else { throw SwiftSymbolError.compilerFailure }
            trees.append(tree)
        }
        var declarations: [Declaration] = []
        let tokenIndexes = tokens.map { Dictionary(uniqueKeysWithValues: $0.enumerated().map { ($0.element.start, $0.offset) }) }
        for (index, tree) in trees.enumerated() {
            try walk(tree) { node in
                let nodeKind = node["_kind"] as? String
                if ["class_decl", "struct_decl", "enum_decl"].contains(nodeKind ?? ""),
                   let inheritance = node["inherits"] as? [String: Any],
                   let conformances = inheritance["conformances"] as? [[String: Any]],
                   conformances.contains(where: { ($0["source_kind"] as? String) != "synthesized" }) {
                    throw SwiftSymbolError.unsupported
                }
                guard node["implicit"] as? Bool != true,
                      nodeKind == (kind == .classes ? "class_decl" : "func_decl"),
                      let usr = node["usr"] as? String, !usr.isEmpty,
                      let nameObject = node["name"] as? [String: Any],
                      let base = nameObject["base_name"] as? [String: Any], let name = base["name"] as? String,
                      let range = node["range"] as? [String: Any], let start = range["start"] as? Int,
                      let end = range["end"] as? Int else { return }
                // No initializers, accessors or operators; only ordinary named declarations.
                guard identifier(name), let keyword = tokenIndexes[index][start], tokens[index][keyword].text == (kind == .classes ? "class" : "func"),
                      keyword + 1 < tokens[index].count, tokens[index][keyword + 1].text == name,
                      tokens[index][keyword + 1].end <= end else { throw SwiftSymbolError.unsupported }
                declarations.append(.init(usr: usr, name: name, file: index, offset: tokens[index][keyword + 1].start))
            }
        }
        guard !declarations.isEmpty, declarations.count <= 500,
              Set(declarations.map(\.usr)).count == declarations.count else { throw SwiftSymbolError.unsupported }
        let allNames = Set(tokens.flatMap { $0.map(\.text) })
        let entries: [SwiftSymbolMapping.Entry]
        if let mappingJSON {
            guard mappingJSON.utf8.count <= 1_048_576, let bytes = mappingJSON.data(using: .utf8) else { throw SwiftSymbolError.invalidMapping }
            let imported = try JSONDecoder().decode(SwiftSymbolMapping.self, from: bytes)
            guard imported.schemaVersion == 1, imported.kind == kind, imported.scopeSHA256 == scopeHash,
                  imported.entries.count == declarations.count else { throw SwiftSymbolError.invalidMapping }
            entries = imported.entries
        } else {
            entries = declarations.sorted { $0.usr < $1.usr }.map {
                .init(usr: $0.usr, original: $0.name, replacement: prefix + FileDigest.sha256(Data($0.usr.utf8)).prefix(16))
            }
        }
        guard Set(entries.map(\.usr)).count == entries.count, Set(entries.map(\.replacement)).count == entries.count else { throw SwiftSymbolError.invalidMapping }
        // A renamed name spelled inside any string may be a runtime lookup; refuse rather than leave it stale.
        guard !entries.contains(where: { stringWords.contains($0.original) }) else { throw SwiftSymbolError.ambiguousReference }
        for entry in entries {
            guard declarations.contains(where: { $0.usr == entry.usr && $0.name == entry.original }), identifier(entry.replacement),
                  entry.replacement.utf8.count <= 128, !allNames.contains(entry.replacement) else { throw SwiftSymbolError.invalidMapping }
        }
        var edits = Array(repeating: [Int: String](), count: sources.count)
        for declaration in declarations {
            let entry = entries.first { $0.usr == declaration.usr }!
            edits[declaration.file][declaration.offset] = entry.replacement
        }
        for (index, tree) in trees.enumerated() {
            try walk(tree) { node in
                guard let range = node["range"] as? [String: Any], let start = range["start"] as? Int,
                      let tokenIndex = tokenIndexes[index][start] else { return }
                let token = tokens[index][tokenIndex]
                if kind == .methods, node["_kind"] as? String == "declref_expr",
                   let decl = node["decl"] as? [String: Any], let usr = decl["decl_usr"] as? String,
                   let entry = entries.first(where: { $0.usr == usr }), token.text == entry.original {
                    edits[index][start] = entry.replacement
                }
                if kind == .classes, node["_kind"] as? String == "type_expr",
                   let type = node["type"] as? String,
                   let entry = entries.first(where: { token.text == $0.original && type == "$s" + $0.usr.dropFirst(2) + "mD" }) {
                    edits[index][start] = entry.replacement
                }
            }
        }
        for (index, lexical) in tokens.enumerated() {
            for token in lexical where entries.contains(where: { $0.original == token.text }) {
                try Task.checkCancellation()
                guard edits[index][token.start] != nil else { throw SwiftSymbolError.ambiguousReference }
            }
        }
        let provenance = CandidateProvenance(providerID: UUID(uuidString: "9A8C4350-9F3E-493F-82F7-7E0DA3E66389")!, modelID: "local-swift-compiler-symbols", templateVersion: "usr-v1")
        var candidates: [RefactorCandidate] = []
        var projectedTotal = 0
        for index in sources.indices {
            var projected = sources[index].count
            for (offset, replacement) in edits[index] {
                guard let tokenIndex = tokenIndexes[index][offset] else { throw SwiftSymbolError.ambiguousReference }
                let token = tokens[index][tokenIndex]
                projected += replacement.utf8.count - (token.end - token.start)
            }
            guard projected <= 1_048_576, projected <= 4 * 1_048_576 - projectedTotal else { throw CandidateError.outputLimit }
            projectedTotal += projected
            var data = sources[index]
            for (offset, replacement) in edits[index].sorted(by: { $0.key > $1.key }) {
                try Task.checkCancellation()
                guard let tokenIndex = tokenIndexes[index][offset] else { throw SwiftSymbolError.ambiguousReference }
                let token = tokens[index][tokenIndex]
                data.replaceSubrange(offset..<token.end, with: replacement.utf8)
            }
            try data.write(to: URL(fileURLWithPath: paths[index]), options: .atomic)
            if data != sources[index] {
                candidates.append(.init(replacement: .init(relativePath: files[index].relativePath, expectedOriginalSHA256: files[index].sha256, replacement: data), provenance: provenance))
            }
        }
        let checked = try await OwnedProcessRunner.run(executable: xcrun, arguments: ["swiftc", "-frontend", "-typecheck"] + common + paths,
            directory: directory, environment: env, maxOutputBytes: 65_536, timeout: .seconds(60))
        guard checked.exitCode == 0 else { throw SwiftSymbolError.compilerFailure }
        for file in files {
            try Task.checkCancellation()
            guard FileDigest.sha256(try StegoResourceLoader.readRegularFile(from: ChangeValidator.file(root: root, relativePath: file.relativePath), maxBytes: 1_048_576)) == file.sha256 else { throw ChangeError.conflict(file.relativePath) }
        }
        return .init(mapping: .init(schemaVersion: 1, kind: kind, scopeSHA256: scopeHash, entries: entries), candidates: candidates)
    }

    /// String-to-symbol runtime lookups: a name can be assembled at runtime (concatenation,
    /// formatting), which no lexical check can follow, so any use refuses the whole scope.
    private static let runtimeLookups: Set<String> = ["NSClassFromString", "NSSelectorFromString", "NSProtocolFromString",
        "NSStringFromClass", "NSStringFromSelector", "NSStringFromProtocol", "Selector", "classNamed",
        "objc_getClass", "objc_lookUpClass", "objc_getProtocol", "objc_getRequiredClass", "sel_registerName", "sel_getUid", "dlsym"]

    /// SDK modules whose Swift overlays add no Objective-C runtime UI surface to this profile.
    private static let systemModules: Set<String> = ["Swift", "Foundation", "Dispatch", "Darwin"]

    /// Leading whole-module imports only: each `import <Module>` starts at column 0, names an
    /// allowlisted SDK module and ends the line. Returns the number of tokens they occupy.
    private func leadingSystemImports(_ data: Data, _ tokens: [Token]) throws -> Int {
        let bytes = [UInt8](data)
        var index = 0
        while index < tokens.count, tokens[index].text == "import" {
            guard index + 1 < tokens.count else { throw SwiftSymbolError.unsupported }
            let keyword = tokens[index], module = tokens[index + 1]
            guard keyword.start == 0 || bytes[keyword.start - 1] == 10,
                  Self.systemModules.contains(module.text),
                  bytes[keyword.end..<module.start].allSatisfy({ $0 == 32 || $0 == 9 }) else { throw SwiftSymbolError.unsupported }
            var cursor = module.end
            while cursor < bytes.count, bytes[cursor] == 32 || bytes[cursor] == 9 || bytes[cursor] == 13 { cursor += 1 }
            guard cursor == bytes.count || bytes[cursor] == 10 else { throw SwiftSymbolError.unsupported }
            index += 2
        }
        return index
    }

    private func identifier(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard let first = bytes.first, first == 95 || (65...90).contains(first) || (97...122).contains(first) else { return false }
        return bytes.allSatisfy { $0 == 95 || (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) }
    }

    private func walk(_ value: Any, visit: ([String: Any]) throws -> Void) throws {
        try Task.checkCancellation()
        if let node = value as? [String: Any] { try visit(node); for child in node.values { try walk(child, visit: visit) } }
        else if let array = value as? [Any] { for child in array { try walk(child, visit: visit) } }
    }

    /// ASCII identifiers only. Skip nested comments; single-line strings without interpolation are
    /// skipped and their identifier-like words collected. Refuse interpolation, raw, multiline,
    /// unterminated strings and unknown escapes rather than miss embedded code.
    private func lex(_ data: Data, stringWords: inout Set<String>) throws -> [Token] {
        let bytes = Array(data); var index = 0; var result: [Token] = []
        guard String(data: data, encoding: .utf8) != nil, !bytes.contains(0) else { throw SwiftSymbolError.unsupported }
        while index < bytes.count {
            let byte = bytes[index]
            if index + 1 < bytes.count, byte == 47, bytes[index + 1] == 47 {
                while index < bytes.count, bytes[index] != 10 { index += 1 }; continue
            }
            if index + 1 < bytes.count, byte == 47, bytes[index + 1] == 42 {
                index += 2; var depth = 1
                while index + 1 < bytes.count, depth > 0 {
                    if bytes[index] == 47, bytes[index + 1] == 42 { depth += 1; index += 2 }
                    else if bytes[index] == 42, bytes[index + 1] == 47 { depth -= 1; index += 2 }
                    else { index += 1 }
                }
                guard depth == 0 else { throw SwiftSymbolError.unsupported }; continue
            }
            // String-based dynamic names and regex interpolation cannot be
            // established by this profile. Refuse rather than leave stale names.
            if byte == 34 {
                guard !(index + 2 < bytes.count && bytes[index + 1] == 34 && bytes[index + 2] == 34) else { throw SwiftSymbolError.unsupported }
                index += 1
                var word: [UInt8] = []
                func flush() {
                    if let first = word.first, first == 95 || (65...90).contains(first) || (97...122).contains(first) {
                        stringWords.insert(String(decoding: word, as: UTF8.self))
                    }
                    word = []
                }
                while true {
                    guard index < bytes.count, bytes[index] != 10, bytes[index] != 13 else { throw SwiftSymbolError.unsupported }
                    let c = bytes[index]
                    if c == 34 { flush(); index += 1; break }
                    if c == 92 {
                        guard index + 1 < bytes.count else { throw SwiftSymbolError.unsupported }
                        let escaped = bytes[index + 1]
                        if [48, 92, 116, 110, 114, 34, 39].contains(escaped) { flush(); index += 2; continue }
                        guard escaped == 117, index + 2 < bytes.count, bytes[index + 2] == 123 else { throw SwiftSymbolError.unsupported }
                        var cursor = index + 3, digits = 0
                        while cursor < bytes.count, digits < 8, (48...57).contains(bytes[cursor]) || (65...70).contains(bytes[cursor]) || (97...102).contains(bytes[cursor]) {
                            cursor += 1; digits += 1
                        }
                        guard digits > 0, cursor < bytes.count, bytes[cursor] == 125,
                              let value = UInt32(String(decoding: bytes[(index + 3)..<cursor], as: UTF8.self), radix: 16) else { throw SwiftSymbolError.unsupported }
                        // Decode so an escaped identifier character cannot split a word (`F\u{6F}o` is `Foo`).
                        if value < 128, value == 95 || (65...90).contains(value) || (97...122).contains(value) || (48...57).contains(value) {
                            word.append(UInt8(value))
                        } else { flush() }
                        index = cursor + 1
                        continue
                    }
                    if c == 95 || (65...90).contains(c) || (97...122).contains(c) || (48...57).contains(c) { word.append(c) } else { flush() }
                    index += 1
                }
                continue
            }
            if byte == 47 { throw SwiftSymbolError.unsupported }
            guard byte < 128, ![35, 64, 96, 92].contains(byte) else { throw SwiftSymbolError.unsupported }
            if byte == 95 || (65...90).contains(byte) || (97...122).contains(byte) {
                let start = index; index += 1
                while index < bytes.count, bytes[index] == 95 || (65...90).contains(bytes[index]) || (97...122).contains(bytes[index]) || (48...57).contains(bytes[index]) { index += 1 }
                result.append(.init(text: String(decoding: bytes[start..<index], as: UTF8.self), start: start, end: index))
            } else { index += 1 }
        }
        return result
    }
}
