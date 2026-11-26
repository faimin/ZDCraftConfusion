import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@Suite(.serialized) @MainActor struct InjectionPanelModelTests {
    @Test func multilineSymbolInclusionsReachEveryBatchFileWithoutWrites() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = Data("@interface A\n+ (int)answer;\n+ (int)keep;\n@end\n@implementation A\n+ (int)answer { return 42; }\n+ (int)keep { return 9; }\n@end\n".utf8)
        for name in ["A.m", "B.m"] { try source.write(to: root.appendingPathComponent(name)) }
        let snapshot = try await ProjectScanner().scan(root: root)
        let model = InjectionPanelModel(changeStore: ChangeStore(storageDirectory: root.appendingPathComponent("backups")))
        model.useMethodBody = true
        model.includingSymbols = "answer\r\nkeep\n"
        model.excludingSymbols = "keep"
        await model.generateBatch(snapshot: snapshot, paths: ["B.m", "A.m"], seed: 42, complexity: 1)
        #expect(model.review.candidates.count == 2)
        for candidate in model.review.candidates {
            let text = String(decoding: candidate.replacement.replacement, as: UTF8.self)
            #expect(text.components(separatedBy: "\nif (0) {").count == 2)
            #expect(text.contains("+ (int)keep { return 9; }"))
            #expect(try Data(contentsOf: root.appendingPathComponent(candidate.replacement.relativePath)) == source)
        }
    }

    @Test func symbolFiltersReachBodyGenerationAndInvalidateOldReview() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = Data("@interface A\n+ (int)answer;\n+ (int)keep;\n@end\n@implementation A\n+ (int)answer { return 42; }\n+ (int)keep { return 9; }\n@end\n".utf8)
        let file = root.appendingPathComponent("A.m")
        try source.write(to: file)
        let snapshot = try await ProjectScanner().scan(root: root)
        let model = InjectionPanelModel(changeStore: ChangeStore(storageDirectory: root.appendingPathComponent("backups")))
        model.useMethodBody = true
        model.excludingSymbols = "keep"
        await model.generate(snapshot: snapshot, path: "A.m", seed: 42, complexity: 1)
        let candidate = try #require(model.review.candidates.first)
        #expect(String(decoding: candidate.replacement.replacement, as: UTF8.self).contains("+ (int)keep { return 9; }"))
        model.includingSymbols = "missing"
        #expect(model.review.candidates.isEmpty)
        #expect(model.review.preview == nil)
        #expect(model.status == "配置已改变；旧候选已清除，请重新生成。")
        await model.generate(snapshot: snapshot, path: "A.m", seed: 42, complexity: 1)
        #expect(model.review.candidates.isEmpty)
        model.useMethodBody = false
        await model.generate(snapshot: snapshot, path: "A.m", seed: 42, complexity: 1)
        #expect(model.review.candidates.isEmpty)
        #expect(try Data(contentsOf: file) == source)
    }

    @Test func objectiveCBodyModePublishesReviewWithoutWriting() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = Data("@interface A\n+ (int)answer;\n@end\n@implementation A\n+ (int)answer { return 42; }\n@end\n".utf8)
        let file = root.appendingPathComponent("A.m")
        try source.write(to: file)
        let snapshot = try await ProjectScanner().scan(root: root)
        let model = InjectionPanelModel(changeStore: ChangeStore(storageDirectory: root.appendingPathComponent("backups")))
        model.useMethodBody = true
        await model.generate(snapshot: snapshot, path: "A.m", seed: 42, complexity: 2)
        #expect(model.review.candidates.count == 1)
        #expect(model.review.syntaxResults["A.m"]?.language == .objectiveC)
        #expect(model.review.preview?.original == source)
        #expect(model.review.applicationApproval == nil)
        #expect(try Data(contentsOf: file) == source)
    }
    @Test func mixedSwiftObjectiveCPlanPublishesLanguageBoundCandidatesWithoutWrites() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("struct A {}\n".utf8).write(to: root.appendingPathComponent("A.swift"))
        try Data("int answer(void) { return 42; }\n".utf8).write(to: root.appendingPathComponent("B.m"))
        let snapshot = try await ProjectScanner().scan(root: root)
        let paths = try SwiftInjectionPlan.select(paths: snapshot.files.map(\.relativePath), percent: 100, seed: 42, includeObjectiveC: true)
        let model = InjectionPanelModel(changeStore: ChangeStore(storageDirectory: root.appendingPathComponent("backups")))
        await model.generateBatch(snapshot: snapshot, paths: paths, seed: 42, complexity: 1)
        #expect(model.review.candidates.count == 2)
        #expect(model.review.syntaxResults["A.swift"]?.language == .swift)
        #expect(model.review.syntaxResults["B.m"]?.language == .objectiveC)
        #expect(model.review.batchApplicationApproval == nil)
        for file in snapshot.files { #expect(FileDigest.sha256(try Data(contentsOf: root.appendingPathComponent(file.relativePath))) == file.sha256) }
    }
    @Test func plannedBatchGeneratesAllCandidatesWithoutImplicitWrites() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["A", "B"] { try Data("struct \(name) {}\n".utf8).write(to: root.appendingPathComponent("\(name).swift")) }
        let snapshot = try await ProjectScanner().scan(root: root)
        let model = InjectionPanelModel(changeStore: ChangeStore(storageDirectory: root.appendingPathComponent("backups")))
        await model.generateBatch(snapshot: snapshot, paths: ["A.swift", "B.swift"], seed: 42, complexity: 1)
        #expect(model.review.candidates.count == 2)
        #expect(model.review.syntaxResults.count == 2)
        #expect(model.review.batchApplicationApproval == nil)
        for file in snapshot.files { #expect(FileDigest.sha256(try Data(contentsOf: root.appendingPathComponent(file.relativePath))) == file.sha256) }
    }
    @Test func generationDoesNotApplyAndChangedSnapshotIsRejected() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("A.swift")
        let original = Data("struct Sample {}\n".utf8)
        try original.write(to: file)
        let snapshot = try await ProjectScanner().scan(root: root)
        let model = InjectionPanelModel(changeStore: ChangeStore(storageDirectory: root.appendingPathComponent("backups")))
        await model.generate(snapshot: snapshot, path: "A.swift", seed: 42, complexity: 2)
        #expect(model.review.candidates.count == 1)
        #expect(model.review.preview?.original == original)
        #expect(model.review.applicationApproval == nil)
        #expect(try Data(contentsOf: file) == original)
        try Data("struct Changed {}\n".utf8).write(to: file)
        await model.generate(snapshot: snapshot, path: "A.swift", seed: 42, complexity: 2)
        #expect(model.review.candidates.isEmpty)
        #expect(model.review.preview == nil)
    }
}
