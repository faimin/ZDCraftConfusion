import Foundation
import Testing
@testable import ConfutionCore

@Suite(.serialized) struct SwiftSymbolToolTests {
    @Test func synthesizedProtocolWitnessesMustNotBeRenamed() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        try project.write("A.swift", "struct Payload: Encodable { let value: Int; func encode(to encoder: any Encoder) throws {} }\n")
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        await #expect(throws: SwiftSymbolError.self) {
            try await SwiftSymbolTool().generate(snapshot: snapshot, kind: .methods, prefix: "cf_")
        }
    }
    @Test func semanticMethodMappingRewritesCrossFileCallAndRestores() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.swift", "final class Engine { func answer(value: Int) -> Int { value } }\n")
        try project.write("B.swift", "func use() -> Int { Engine().answer(value: 42) }\n// answer stays a comment\n")
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let tool = SwiftSymbolTool()
        let result = try await tool.generate(snapshot: snapshot, kind: .methods, prefix: "cf_")
        #expect(result.mapping.entries.contains { $0.original == "answer" && $0.replacement.hasPrefix("cf_") })
        #expect(result.candidates.count == 2)
        let output = result.candidates.map { String(decoding: $0.replacement.replacement, as: UTF8.self) }.joined()
        #expect(output.contains("// answer stays a comment"))
        #expect(!output.contains(".answer("))
        let reused = try await tool.generate(snapshot: snapshot, kind: .methods, prefix: "ignored_", mappingJSON: result.mapping.json())
        #expect(reused.candidates.map(\.replacement.replacement) == result.candidates.map(\.replacement.replacement))
        let validator = SwiftSyntaxValidator()
        var validations: [String: SyntaxValidationResult] = [:]
        for item in result.candidates { validations[item.replacement.relativePath] = try await validator.validate(item) }
        let store = ChangeStore(storageDirectory: storage.url), gate = CandidateApplication(store: store)
        let approval = try await gate.prepareBatch(root: project.url, candidates: result.candidates, validations: validations)
        let id = try await gate.confirmBatch(id: approval.id)
        try await store.restore(transactionID: id)
        for entry in snapshot.files {
            #expect(FileDigest.sha256(try Data(contentsOf: project.url.appendingPathComponent(entry.relativePath))) == entry.sha256)
        }
    }

    @Test func classMappingUsesCompilerTypeReferencesAndProtectsAmbiguity() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        let file = try project.write("A.swift", "final class Engine {}\nfunc use() { _ = Engine() }\n")
        let tool = SwiftSymbolTool()
        var snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let result = try await tool.generate(snapshot: snapshot, kind: .classes, prefix: "CF_")
        #expect(result.mapping.entries.count == 1)
        #expect(!String(decoding: result.candidates[0].replacement.replacement, as: UTF8.self).contains("Engine"))
        try Data("final class Engine {}\nfunc use(_ value: Engine) {}\n".utf8).write(to: file)
        snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        await #expect(throws: (any Error).self) { try await tool.generate(snapshot: snapshot, kind: .classes, prefix: "CF_") }
        await #expect(throws: (any Error).self) {
            try await tool.generate(snapshot: snapshot, kind: .classes, prefix: "CF_", mappingJSON: result.mapping.json())
        }
    }
}
