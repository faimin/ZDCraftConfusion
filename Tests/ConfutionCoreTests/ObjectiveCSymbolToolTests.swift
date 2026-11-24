import Foundation
import Testing
@testable import ConfutionCore

struct ObjectiveCSymbolToolTests {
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
