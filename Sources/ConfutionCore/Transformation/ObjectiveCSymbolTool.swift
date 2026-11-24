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
