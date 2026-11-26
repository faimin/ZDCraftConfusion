import Foundation
import Testing
@testable import ConfutionCore

@Suite(.serialized) struct SwiftSymbolToolTests {
    @Test func nestedClassesWithSameSpellingUseDistinctCompilerIdentities() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.swift", "enum First { final class Item { func one() -> Int { 1 } } ; static func make() -> Int { Item().one() } }\nenum Second { final class Item { func two() -> Int { 2 } } ; static func make() -> Int { Item().two() } }\n")
        let snapshot = try await ProjectScanner().scan(root: project.url)
        let tool = SwiftSymbolTool()
        let result = try await tool.generate(snapshot: snapshot, kind: .classes, prefix: "CF_")
        #expect(result.mapping.entries.count == 2)
        #expect(Set(result.mapping.entries.map(\.usr)).count == 2)
        #expect(Set(result.mapping.entries.map(\.replacement)).count == 2)
        let text = String(decoding: try #require(result.candidates.first).replacement.replacement, as: UTF8.self)
        #expect(!text.contains("Item"))
        let reused = try await tool.generate(snapshot: snapshot, kind: .classes, prefix: "ignored_", mappingJSON: result.mapping.json())
        #expect(reused.candidates.map(\.replacement.replacement) == result.candidates.map(\.replacement.replacement))
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(.init(projectRoot: project.url, replacements: result.candidates.map(\.replacement)))
        try await store.restore(transactionID: id)
        for file in snapshot.files {
            #expect(FileDigest.sha256(try Data(contentsOf: project.url.appendingPathComponent(file.relativePath))) == file.sha256)
        }
    }

    @Test func sameSpellingNonMethodReferenceStillBlocksOverloadMapping() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        try project.write("A.swift", "struct A { func answer(_ x: Int) -> Int { x }; func answer(_ x: Bool) -> Int { 1 } }\nfunc use() -> Int { let answer = 42; return answer }\n")
        let snapshot = try await ProjectScanner().scan(root: project.url)
        await #expect(throws: SwiftSymbolError.ambiguousReference) {
            try await SwiftSymbolTool().generate(snapshot: snapshot, kind: .methods, prefix: "cf_")
        }
    }

    @Test func overloadsAndSameNamesInDifferentScopesUseDistinctCompilerIdentities() async throws {
        let project = try TestDirectory(), harness = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); harness.remove(); storage.remove() }
        try project.write("A.swift", """
        struct First {
            func answer(_ value: Int) -> Int { value + 1 }
            func answer(_ value: Bool) -> Int { value ? 40 : 0 }
        }
        struct Second { func answer(_ value: Int) -> Int { value + 2 } }
        """)
        try project.write("B.swift", "func use() -> Int { First().answer(true) + First().answer(0) + Second().answer(-1) }\n")
        let snapshot = try await ProjectScanner().scan(root: project.url)
        let main = try harness.write("main.swift", "print(use())\n")
        let binary = harness.url.appendingPathComponent("program")
        func output() async throws -> Data {
            let result = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
                arguments: ["swiftc"] + snapshot.files.map { project.url.appendingPathComponent($0.relativePath).path } + [main.path, "-o", binary.path],
                directory: harness.url, timeout: .seconds(90))
            #expect(result.exitCode == 0)
            let execution = try await OwnedProcessRunner.run(executable: binary, arguments: [], directory: harness.url)
            #expect(execution.exitCode == 0)
            return execution.output
        }
        #expect(try await output() == Data("42\n".utf8))
        let tool = SwiftSymbolTool()
        let result = try await tool.generate(snapshot: snapshot, kind: .methods, prefix: "cf_")
        let overloads = result.mapping.entries.filter { $0.original == "answer" }
        #expect(overloads.count == 3)
        #expect(Set(overloads.map(\.usr)).count == 3)
        #expect(Set(overloads.map(\.replacement)).count == 3)
        let reused = try await tool.generate(snapshot: snapshot, kind: .methods, prefix: "unused_", mappingJSON: result.mapping.json())
        #expect(reused.candidates.map(\.replacement.replacement) == result.candidates.map(\.replacement.replacement))
        let duplicateNames = SwiftSymbolMapping(schemaVersion: 1, kind: .methods, scopeSHA256: result.mapping.scopeSHA256,
            entries: result.mapping.entries.map { .init(usr: $0.usr, original: $0.original, replacement: "cf_duplicate") })
        await #expect(throws: SwiftSymbolError.invalidMapping) {
            try await tool.generate(snapshot: snapshot, kind: .methods, prefix: "cf_", mappingJSON: duplicateNames.json())
        }
        // Keep the external synthetic harness entry point unchanged.
        let entry = try #require(result.mapping.entries.first { $0.original == "use" })
        try Data("print(\(entry.replacement)())\n".utf8).write(to: main)
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(.init(projectRoot: project.url, replacements: result.candidates.map(\.replacement)))
        #expect(try await output() == Data("42\n".utf8))
        try await store.restore(transactionID: id)
        for file in snapshot.files {
            #expect(FileDigest.sha256(try Data(contentsOf: project.url.appendingPathComponent(file.relativePath))) == file.sha256)
        }
    }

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
