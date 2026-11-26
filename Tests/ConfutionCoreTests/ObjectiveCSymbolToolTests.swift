import Foundation
import Testing
@testable import ConfutionCore

struct ObjectiveCSymbolToolTests {
    @Test func closedContextRefusesUnrelatedOwnersDynamicSelectorsAndStaleHeaders() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        try project.write("A.h", "@interface A\n- (int)answer;\n@end\n@interface B\n- (int)answer;\n@end\n")
        try project.write("A.m", "#import \"A.h\"\n@implementation A\n- (int)answer { return 1; }\n@end\n@implementation B\n- (int)answer { return 2; }\n@end\n")
        var snapshot = try await ProjectScanner().scan(root: project.url)
        await #expect(throws: SwiftSymbolError.ambiguousReference) {
            try await ObjectiveCSymbolTool().generateContext(snapshot: snapshot, prefix: "cf_")
        }
        try project.write("A.h", "@interface A\n- (int)answer;\n@end\n")
        try project.write("A.m", "#import \"A.h\"\n@implementation A\n- (int)answer { return 1; }\n@end\nSEL use(void) { return @selector(answer); }\n")
        snapshot = try await ProjectScanner().scan(root: project.url)
        await #expect(throws: SwiftSymbolError.unsupported) {
            try await ObjectiveCSymbolTool().generateContext(snapshot: snapshot, prefix: "cf_")
        }
        try project.write("A.m", "#import \"A.h\"\n@implementation A\n- (int)answer { return 1; }\n@end\n")
        snapshot = try await ProjectScanner().scan(root: project.url)
        try project.write("A.h", "@interface A\n- (int)changed;\n@end\n")
        await #expect(throws: ChangeError.self) {
            try await ObjectiveCSymbolTool().generateContext(snapshot: snapshot, prefix: "cf_")
        }
    }

    @Test func closedHeaderContextRewritesDeclarationsAndCrossFileMessagesAndRestores() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.h", "@interface Engine\n- (int)answer:(int)x plus:(int)y;\n@end\n")
        try project.write("A.m", "#import \"A.h\"\n@implementation Engine\n- (int)answer:(int)x plus:(int)y { return x + y; }\n@end\n")
        try project.write("Use.m", "#import \"A.h\"\nint use(Engine *e) { return [e answer:40 plus:2]; }\n")
        let snapshot = try await ProjectScanner().scan(root: project.url)
        let engine = ObjectiveCSymbolTool()
        let result = try await engine.generateContext(snapshot: snapshot, prefix: "cf_")
        #expect(result.mapping.schemaVersion == 2)
        #expect(result.mapping.entries.count == 1)
        #expect(result.mapping.entries.first?.original == "answer:plus:")
        #expect(result.candidates.map(\.replacement.relativePath).sorted() == ["A.h", "A.m", "Use.m"])
        let entry = try #require(result.mapping.entries.first)
        let parts = entry.replacement.split(separator: ":").map(String.init)
        for candidate in result.candidates {
            let original = try String(contentsOf: project.url.appendingPathComponent(candidate.replacement.relativePath), encoding: .utf8)
            let expected = original.replacingOccurrences(of: "answer:", with: parts[0] + ":")
                .replacingOccurrences(of: "plus:", with: parts[1] + ":")
            #expect(candidate.replacement.replacement == Data(expected.utf8))
        }
        let reused = try await engine.generateContext(snapshot: snapshot, prefix: "ignored_", mappingJSON: result.mapping.json())
        #expect(reused.candidates.map(\.replacement.replacement) == result.candidates.map(\.replacement.replacement))
        #expect(try await ObjectiveCContextValidator().validate(snapshot: snapshot, candidates: result.candidates) == .passed)
        for file in snapshot.files {
            #expect(FileDigest.sha256(try Data(contentsOf: project.url.appendingPathComponent(file.relativePath))) == file.sha256)
        }
        let gate = CandidateApplication(store: ChangeStore(storageDirectory: storage.url))
        await #expect(throws: ProviderError.invalidConfiguration) {
            try await gate.prepareBatch(root: project.url, candidates: result.candidates, validations: result.validations)
        }
        // Core transaction fixture only: the public syntax gate must not authorize headers.
        let root = project.url.standardizedFileURL.resolvingSymlinksInPath()
        let attributes = try FileManager.default.attributesOfItem(atPath: root.path)
        let device = try #require(attributes[.systemNumber] as? NSNumber)
        let inode = try #require(attributes[.systemFileNumber] as? NSNumber)
        let id = try await ChangeStore(storageDirectory: storage.url).apply(
            .init(projectRoot: root, replacements: result.candidates.map(\.replacement)),
            expectedRoot: (device.uint64Value, inode.uint64Value), maxFileBytes: 1_048_576)
        try await ChangeStore(storageDirectory: storage.url).restore(transactionID: id)
        for file in snapshot.files {
            #expect(FileDigest.sha256(try Data(contentsOf: project.url.appendingPathComponent(file.relativePath))) == file.sha256)
        }
        let json = try result.mapping.json().replacingOccurrences(of: "\"schemaVersion\" : 2", with: "\"schemaVersion\" : 1")
        await #expect(throws: SwiftSymbolError.self) { try await engine.generateContext(snapshot: snapshot, prefix: "cf_", mappingJSON: json) }
        let invalidMappings: [ObjectiveCSymbolMapping] = [
            .init(schemaVersion: 2, scopeSHA256: String(repeating: "0", count: 64), entries: result.mapping.entries),
            .init(schemaVersion: 2, scopeSHA256: result.mapping.scopeSHA256, entries: [.init(original: entry.original, replacement: "duplicate:duplicate:")]),
            .init(schemaVersion: 2, scopeSHA256: result.mapping.scopeSHA256, entries: [.init(original: entry.original, replacement: "mapped::second:")]),
            .init(schemaVersion: 2, scopeSHA256: result.mapping.scopeSHA256, entries: [.init(original: entry.original, replacement: "answer:mapped:")])
        ]
        for invalid in invalidMappings {
            await #expect(throws: SwiftSymbolError.invalidMapping) {
                try await engine.generateContext(snapshot: snapshot, prefix: "cf_", mappingJSON: invalid.json())
            }
        }
    }

    @Test func preprocessingDigraphAndImplicitEnumerationAreBlocked() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        for text in [
            "%:include <stddef.h>\n__attribute__((objc_root_class)) @interface E\n- (int)answer;\n@end\n@implementation E\n- (int)answer { return 42; }\n@end\n",
            "__attribute__((objc_root_class)) @interface E\n- (unsigned long)countByEnumeratingWithState:(void *)state objects:(id *)objects count:(unsigned long)count;\n@end\n@implementation E\n- (unsigned long)countByEnumeratingWithState:(void *)state objects:(id *)objects count:(unsigned long)count { return 0; }\n@end\nvoid use(E *e) { for (id item in e) {} }\n"
        ] {
            try project.write("A.m", text)
            let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
            await #expect(throws: (any Error).self) { try await ObjectiveCSymbolTool().generate(snapshot: snapshot, prefix: "cf_") }
        }
    }
    @Test func clangRewritesMultiArgumentDeclarationsAndMessagesAndRestores() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.m", """
        __attribute__((objc_root_class)) @interface Engine
        - (int)answer:(int)value plus:(int)other;
        @end
        @implementation Engine
        - (int)answer:(int)value plus:(int)other { return value + other; }
        @end
        int use(Engine *e) { return [e answer:40 plus:2]; }
        // answer:plus: remains a comment
        """)
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let result = try await ObjectiveCSymbolTool().generate(snapshot: snapshot, prefix: "cf_")
        #expect(result.mapping.entries.count == 1)
        #expect(result.mapping.entries[0].original == "answer:plus:")
        #expect(result.mapping.entries[0].replacement.split(separator: ":").count == 2)
        let text = String(decoding: result.candidates[0].replacement.replacement, as: UTF8.self)
        #expect(text.contains("// answer:plus: remains a comment"))
        #expect(!text.contains("[e answer:"))
        let gate = CandidateApplication(store: ChangeStore(storageDirectory: storage.url))
        let resultHash = FileDigest.sha256(result.candidates[0].replacement.replacement)
        let approval = try await gate.prepareBatch(root: project.url, candidates: result.candidates,
            validations: ["A.m": .init(replacementSHA256: resultHash, status: .passed, language: .objectiveC)])
        let id = try await gate.confirmBatch(id: approval.id)
        try await ChangeStore(storageDirectory: storage.url).restore(transactionID: id)
        #expect(FileDigest.sha256(try Data(contentsOf: project.url.appendingPathComponent("A.m"))) == snapshot.files[0].sha256)
    }

    @Test func dynamicAndProtocolSelectorsAreRejectedBeforeCandidates() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        try project.write("A.m", "@protocol P\n- (int)answer;\n@end\n")
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        await #expect(throws: (any Error).self) { try await ObjectiveCSymbolTool().generate(snapshot: snapshot, prefix: "cf_") }
    }
}
