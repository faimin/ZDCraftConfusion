import Foundation

public struct ObjectiveCSymbolMapping: Codable, Sendable {
    public struct Entry: Codable, Sendable {
        public let original: String
        public let replacement: String
    }
    public let schemaVersion: Int
    public let scopeSHA256: String
    public let entries: [Entry]
    public func json() throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}

public struct ObjectiveCSymbolResult: Sendable {
    public let mapping: ObjectiveCSymbolMapping
    public let candidates: [RefactorCandidate]
    public let validations: [String: SyntaxValidationResult]
}

/// Clang-backed closed translation unit profile. No preprocessor/includes,
/// superclass/protocol/category/property/runtime-selector or interface-file guesses.
public actor ObjectiveCSymbolTool {
    public init() {}
    private struct Token { let text: String; let start: Int; let end: Int }

    /// Explicit closed local header/.m scope; does not infer project dependencies.
    public func generateContext(snapshot: ProjectSnapshot, prefix: String, mappingJSON: String? = nil) async throws -> ObjectiveCSymbolResult {
        try Task.checkCancellation()
        guard valid(prefix), prefix.utf8.count <= 48 else { throw SwiftSymbolError.unsupported }
        let manifest = try ObjectiveCSourceManifest(snapshot: snapshot)
        var tokens: [String: [Token]] = [:]
        let blocked: Set<String> = ["protocol", "property", "selector", "dynamic", "synthesize", "NSSelectorFromString", "performSelector", "objc_msgSend", "NSClassFromString", "load", "initialize", "dealloc", "forwardInvocation", "methodSignatureForSelector", "respondsToSelector"]
        for file in manifest.files {
            let items = try lex(file.analysisSource)
            guard !items.contains(where: { blocked.contains($0.text) }) else { throw SwiftSymbolError.unsupported }
            tokens[file.relativePath] = items
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionOCSymbols-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        var relativePaths: [String: String] = [:]
        for file in manifest.files {
            let url = directory.appendingPathComponent(file.relativePath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try file.original.write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            relativePaths[url.path] = file.relativePath
        }
        let environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path]
        var nodes: [ObjectiveCASTLocations.LocatedNode] = []
        for file in manifest.files where file.relativePath.hasSuffix(".m") {
            let input = directory.appendingPathComponent(file.relativePath)
            let dump = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
                arguments: ["clang", "-x", "objective-c", "-fsyntax-only", "-fno-modules", "-fno-implicit-modules", "-nostdinc", "-Werror", "-Wno-objc-root-class", "-Xclang", "-ast-dump=json", input.path],
                directory: directory, environment: environment, maxOutputBytes: 16 * 1_048_576, timeout: .seconds(30))
            guard dump.exitCode == 0, let tree = try JSONSerialization.jsonObject(with: dump.output) as? [String: Any] else { throw SwiftSymbolError.compilerFailure }
            try walk(tree) { node in
                guard node["isImplicit"] as? Bool != true, node["range"] != nil else { return }
                if ["ObjCForCollectionStmt", "CallExpr", "ObjCCategoryDecl", "ObjCProtocolDecl", "ObjCPropertyDecl"].contains(node["kind"] as? String ?? "") { throw SwiftSymbolError.unsupported }
                if node["kind"] as? String == "ObjCInterfaceDecl" {
                    guard let superclass = node["super"] as? [String: Any], superclass["id"] as? String == "0x0", node["protocols"] == nil else { throw SwiftSymbolError.unsupported }
                }
            }
            let located = try ObjectiveCASTLocations.collect(tree: tree, inputPath: input.path, allowedFiles: Set(relativePaths.keys))
            guard located.count <= 10_000 - nodes.count else { throw SwiftSymbolError.unsupported }
            nodes += located
        }
        let methods = nodes.filter { $0.node["kind"] as? String == "ObjCMethodDecl" }
        let selectors = Set(methods.compactMap { $0.node["name"] as? String })
        guard !selectors.isEmpty, selectors.count <= 100, !selectors.contains(where: family) else { throw SwiftSymbolError.unsupported }
        for selector in selectors {
            let owners = Set(methods.filter { $0.node["name"] as? String == selector }.compactMap { $0.node["mangledName"] as? String })
            guard owners.count == 1 else { throw SwiftSymbolError.ambiguousReference }
        }
        let scope = FileDigest.sha256(Data(manifest.files.map { "\($0.relativePath)\u{0}\($0.sha256)\n" }.joined().utf8))
        let entries: [ObjectiveCSymbolMapping.Entry]
        if let mappingJSON {
            guard mappingJSON.utf8.count <= 1_048_576 else { throw SwiftSymbolError.invalidMapping }
            let mapping = try JSONDecoder().decode(ObjectiveCSymbolMapping.self, from: Data(mappingJSON.utf8))
            guard mapping.schemaVersion == 2, mapping.scopeSHA256 == scope, mapping.entries.count == selectors.count,
                  Set(mapping.entries.map(\.original)) == selectors else { throw SwiftSymbolError.invalidMapping }
            entries = mapping.entries.sorted { $0.original < $1.original }
        } else {
            entries = selectors.sorted().map { selector in
                let parts = selector.split(separator: ":")
                let replacement = parts.indices.map { prefix + FileDigest.sha256(Data("\(selector):\($0)".utf8)).prefix(12) }.joined(separator: ":") + (selector.hasSuffix(":") ? ":" : "")
                return .init(original: selector, replacement: replacement)
            }
        }
        let existing = Set(tokens.values.flatMap { $0.map(\.text) })
        var names: Set<String> = []
        for entry in entries {
            let parts = entry.replacement.split(separator: ":", omittingEmptySubsequences: false)
            let components = entry.replacement.hasSuffix(":") ? parts.dropLast() : parts[...]
            guard entry.original.split(separator: ":").count == components.count,
                  entry.original.hasSuffix(":") == entry.replacement.hasSuffix(":"),
                  entry.replacement.utf8.count <= 256, !family(entry.replacement) else { throw SwiftSymbolError.invalidMapping }
            for part in components {
                guard valid(String(part)), !existing.contains(String(part)), names.insert(String(part)).inserted else { throw SwiftSymbolError.invalidMapping }
            }
        }
        var edits: [String: [Int: (Int, String)]] = [:]
        for located in nodes {
            try Task.checkCancellation()
            let selector = (located.node["name"] ?? located.node["selector"]) as? String ?? ""
            guard let path = relativePaths[located.file], let file = manifest.files.first(where: { $0.relativePath == path }),
                  located.end < file.original.count, let entry = entries.first(where: { $0.original == selector }) else { throw SwiftSymbolError.ambiguousReference }
            let within = (tokens[path] ?? []).filter { $0.start >= located.start && $0.start <= located.end }
            let old = selector.split(separator: ":").map(String.init), new = entry.replacement.split(separator: ":").map(String.init)
            var cursor = 0
            for index in old.indices {
                guard let position = within.indices.first(where: { position in
                    position >= cursor && within[position].text == old[index] && (!selector.contains(":") || (position + 1 < within.count && within[position + 1].text == ":"))
                }) else { throw SwiftSymbolError.ambiguousReference }
                let token = within[position]
                if let previous = edits[path]?[token.start], previous.0 != token.end || previous.1 != new[index] { throw SwiftSymbolError.ambiguousReference }
                edits[path, default: [:]][token.start] = (token.end, new[index])
                cursor = position + 1
            }
        }
        let originals = Set(entries.flatMap { $0.original.split(separator: ":").map(String.init) })
        var candidates: [RefactorCandidate] = []
        for file in manifest.files {
            for token in tokens[file.relativePath] ?? [] where originals.contains(token.text) {
                guard edits[file.relativePath]?[token.start] != nil else { throw SwiftSymbolError.ambiguousReference }
            }
            guard let changes = edits[file.relativePath], !changes.isEmpty else { continue }
            var replacement = file.original
            var projected = replacement.count
            for (start, edit) in changes { projected += edit.1.utf8.count - (edit.0 - start) }
            guard projected <= 1_048_576 else { throw CandidateError.outputLimit }
            for (start, edit) in changes.sorted(by: { $0.key > $1.key }) { replacement.replaceSubrange(start..<edit.0, with: edit.1.utf8) }
            candidates.append(.init(replacement: .init(relativePath: file.relativePath, expectedOriginalSHA256: file.sha256, replacement: replacement),
                provenance: .init(providerID: UUID(uuidString: "B01AF96E-7A40-4AA2-AB82-97926BEBB74C")!, modelID: "local-clang-selectors", templateVersion: "clang-context-v2")))
        }
        guard try await ObjectiveCContextValidator().validate(snapshot: snapshot, candidates: candidates) == .passed else { throw SwiftSymbolError.compilerFailure }
        try manifest.recheck()
        let validations = Dictionary(uniqueKeysWithValues: candidates.map { candidate in
            (candidate.replacement.relativePath, SyntaxValidationResult(replacementSHA256: FileDigest.sha256(candidate.replacement.replacement), status: .passed, language: .objectiveC))
        })
        return .init(mapping: .init(schemaVersion: 2, scopeSHA256: scope, entries: entries), candidates: candidates, validations: validations)
    }

    public func generate(snapshot: ProjectSnapshot, prefix: String, mappingJSON: String? = nil) async throws -> ObjectiveCSymbolResult {
        try Task.checkCancellation()
        guard snapshot.files.count == 1, let file = snapshot.files.first, file.relativePath.hasSuffix(".m"),
              valid(prefix), prefix.utf8.count <= 48 else { throw SwiftSymbolError.unsupported }
        let root = snapshot.root.standardizedFileURL.resolvingSymlinksInPath()
        let source = try StegoResourceLoader.readRegularFile(from: ChangeValidator.file(root: root, relativePath: file.relativePath), maxBytes: 1_048_576)
        guard FileDigest.sha256(source) == file.sha256 else { throw ChangeError.conflict(file.relativePath) }
        let tokens = try lex(source)
        let blocked: Set<String> = ["protocol", "property", "selector", "dynamic", "synthesize", "NSSelectorFromString", "performSelector", "objc_msgSend", "NSClassFromString", "load", "initialize", "dealloc", "forwardInvocation", "methodSignatureForSelector", "respondsToSelector"]
        guard !tokens.contains(where: { blocked.contains($0.text) }),
              !String(decoding: source, as: UTF8.self).contains("%:") else { throw SwiftSymbolError.unsupported }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionClang-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("Source.m")
        try source.write(to: input); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: input.path)
        let env = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path]
        let dump = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["clang", "-x", "objective-c", "-fsyntax-only", "-Xclang", "-ast-dump=json", input.path],
            directory: directory, environment: env, maxOutputBytes: 16 * 1_048_576, timeout: .seconds(30))
        guard dump.exitCode == 0, let tree = try JSONSerialization.jsonObject(with: dump.output) as? [String: Any] else { throw SwiftSymbolError.compilerFailure }
        var nodes: [[String: Any]] = []
        try walk(tree) { node in
            if node["isImplicit"] as? Bool == true { return }
            guard node["range"] != nil else { return }
            if ["ObjCForCollectionStmt", "CallExpr"].contains(node["kind"] as? String ?? "") { throw SwiftSymbolError.unsupported }
            if node["kind"] as? String == "ObjCInterfaceDecl" {
                guard let superNode = node["super"] as? [String: Any], superNode["id"] as? String == "0x0",
                      node["protocols"] == nil else { throw SwiftSymbolError.unsupported }
            }
            if ["ObjCCategoryDecl", "ObjCProtocolDecl", "ObjCPropertyDecl"].contains(node["kind"] as? String ?? "") { throw SwiftSymbolError.unsupported }
            if ["ObjCMethodDecl", "ObjCMessageExpr"].contains(node["kind"] as? String ?? "") { nodes.append(node) }
        }
        let methods = nodes.filter { $0["kind"] as? String == "ObjCMethodDecl" }
        let selectors = Set(methods.compactMap { $0["name"] as? String })
        guard !selectors.isEmpty, selectors.count <= 100 else { throw SwiftSymbolError.unsupported }
        guard !selectors.contains(where: family) else { throw SwiftSymbolError.unsupported }
        // Same selector must belong to exactly one class (interface + implementation allowed).
        for selector in selectors {
            let owners = Set(methods.filter { $0["name"] as? String == selector }.compactMap { $0["mangledName"] as? String })
            guard owners.count == 1 else { throw SwiftSymbolError.ambiguousReference }
        }
        let entries: [ObjectiveCSymbolMapping.Entry]
        if let mappingJSON {
            guard mappingJSON.utf8.count <= 1_048_576 else { throw SwiftSymbolError.invalidMapping }
            let mapping = try JSONDecoder().decode(ObjectiveCSymbolMapping.self, from: Data(mappingJSON.utf8))
            guard mapping.schemaVersion == 1, mapping.scopeSHA256 == file.sha256,
                  Set(mapping.entries.map(\.original)) == selectors, mapping.entries.count == selectors.count else { throw SwiftSymbolError.invalidMapping }
            entries = mapping.entries
        } else {
            entries = selectors.sorted().map { selector in
                let parts = selector.split(separator: ":").map(String.init)
                let mapped = parts.enumerated().map { prefix + FileDigest.sha256(Data("\(selector):\($0.offset)".utf8)).prefix(12) }.joined(separator: ":") + (selector.hasSuffix(":") ? ":" : "")
                return .init(original: selector, replacement: mapped)
            }
        }
        var names: Set<String> = []
        let existing = Set(tokens.map(\.text))
        for entry in entries {
            let originalParts = entry.original.split(separator: ":"), parts = entry.replacement.split(separator: ":")
            guard originalParts.count == parts.count, entry.original.hasSuffix(":") == entry.replacement.hasSuffix(":"),
                  entry.replacement.utf8.count <= 256, !family(entry.replacement) else { throw SwiftSymbolError.invalidMapping }
            for part in parts { guard valid(String(part)), !existing.contains(String(part)), names.insert(String(part)).inserted else { throw SwiftSymbolError.invalidMapping } }
        }
        var edits: [Int: (Int, String)] = [:]
        for node in nodes {
            try Task.checkCancellation()
            let selector = (node["name"] ?? node["selector"]) as? String ?? ""
            guard let entry = entries.first(where: { $0.original == selector }),
                  let range = node["range"] as? [String: Any], let begin = range["begin"] as? [String: Any], let end = range["end"] as? [String: Any],
                  let start = begin["offset"] as? Int, let finish = end["offset"] as? Int else { throw SwiftSymbolError.ambiguousReference }
            let old = selector.split(separator: ":").map(String.init), new = entry.replacement.split(separator: ":").map(String.init)
            let within = tokens.filter { $0.start >= start && $0.start <= finish }
            var cursor = 0
            for index in old.indices {
                let matches = within.indices.filter { position in
                    position >= cursor && within[position].text == old[index] && (!selector.contains(":") || (position + 1 < within.count && within[position + 1].text == ":"))
                }
                guard let found = matches.first else { throw SwiftSymbolError.ambiguousReference }
                let token = within[found]
                if let previous = edits[token.start], previous.1 != new[index] { throw SwiftSymbolError.ambiguousReference }
                edits[token.start] = (token.end, new[index]); cursor = found + 1
            }
        }
        let oldParts = Set(entries.flatMap { $0.original.split(separator: ":").map(String.init) })
        for token in tokens where oldParts.contains(token.text) {
            guard edits[token.start] != nil else { throw SwiftSymbolError.ambiguousReference }
        }
        var projected = source.count
        for (start, edit) in edits { projected += edit.1.utf8.count - (edit.0 - start) }
        guard projected <= 1_048_576 else { throw CandidateError.outputLimit }
        var replacement = source
        for (start, edit) in edits.sorted(by: { $0.key > $1.key }) { replacement.replaceSubrange(start..<edit.0, with: edit.1.utf8) }
        try replacement.write(to: input, options: .atomic)
        let check = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"), arguments: ["clang", "-x", "objective-c", "-fsyntax-only", input.path], directory: directory, environment: env, timeout: .seconds(30))
        guard check.exitCode == 0 else { throw SwiftSymbolError.compilerFailure }
        guard FileDigest.sha256(try StegoResourceLoader.readRegularFile(from: ChangeValidator.file(root: root, relativePath: file.relativePath), maxBytes: 1_048_576)) == file.sha256 else { throw ChangeError.conflict(file.relativePath) }
        let candidate = RefactorCandidate(replacement: .init(relativePath: file.relativePath, expectedOriginalSHA256: file.sha256, replacement: replacement),
            provenance: .init(providerID: UUID(uuidString: "B01AF96E-7A40-4AA2-AB82-97926BEBB74C")!, modelID: "local-clang-selectors", templateVersion: "clang-v1"))
        return .init(mapping: .init(schemaVersion: 1, scopeSHA256: file.sha256, entries: entries), candidates: [candidate],
            validations: [file.relativePath: .init(replacementSHA256: FileDigest.sha256(replacement), status: .passed, language: .objectiveC)])
    }

    private func valid(_ text: String) -> Bool {
        guard let first = text.utf8.first, first == 95 || (65...90).contains(first) || (97...122).contains(first) else { return false }
        return text.utf8.allSatisfy { $0 == 95 || (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) }
    }
    private func family(_ selector: String) -> Bool {
        let name = String(selector.split(separator: ":").first ?? "").drop(while: { $0 == "_" })
        return ["alloc", "new", "copy", "mutableCopy", "init"].contains { prefix in
            guard name.hasPrefix(prefix) else { return false }
            let rest = name.dropFirst(prefix.count)
            return rest.isEmpty || !(rest.first.map { $0 >= "a" && $0 <= "z" } ?? false)
        }
    }
    private func walk(_ value: Any, visit: ([String: Any]) throws -> Void) throws {
        try Task.checkCancellation()
        if let node = value as? [String: Any] { try visit(node); for child in node.values { try walk(child, visit: visit) } }
        else if let array = value as? [Any] { for child in array { try walk(child, visit: visit) } }
    }
    private func lex(_ data: Data) throws -> [Token] {
        let bytes = Array(data); var index = 0; var result: [Token] = []
        guard String(data: data, encoding: .utf8) != nil else { throw SwiftSymbolError.unsupported }
        while index < bytes.count {
            let byte = bytes[index]
            if index + 1 < bytes.count, byte == 47, bytes[index + 1] == 47 { while index < bytes.count, bytes[index] != 10 { index += 1 }; continue }
            if index + 1 < bytes.count, byte == 47, bytes[index + 1] == 42 {
                index += 2
                while index + 1 < bytes.count, !(bytes[index] == 42 && bytes[index + 1] == 47) { index += 1 }
                guard index + 1 < bytes.count else { throw SwiftSymbolError.unsupported }; index += 2; continue
            }
            guard byte > 0, byte < 128, ![34, 35, 39, 92].contains(byte) else { throw SwiftSymbolError.unsupported }
            let start = index
            if byte == 95 || (65...90).contains(byte) || (97...122).contains(byte) {
                index += 1
                while index < bytes.count, bytes[index] == 95 || (65...90).contains(bytes[index]) || (97...122).contains(bytes[index]) || (48...57).contains(bytes[index]) { index += 1 }
                result.append(.init(text: String(decoding: bytes[start..<index], as: UTF8.self), start: start, end: index))
            } else {
                index += 1
                if byte > 32 { result.append(.init(text: String(UnicodeScalar(byte)), start: start, end: index)) }
            }
        }
        return result
    }
}
