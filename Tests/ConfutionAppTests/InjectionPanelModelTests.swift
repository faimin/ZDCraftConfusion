import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@Suite(.serialized) @MainActor struct InjectionPanelModelTests {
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
