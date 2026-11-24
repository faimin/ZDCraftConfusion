import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct SwiftSymbolPanelModelTests {
    @Test func unsupportedScopeNeverPublishesCandidatesOrApprovalAndResetKeepsMappingText() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("import Foundation\nclass A {}\n".utf8).write(to: root.appendingPathComponent("A.swift"))
        let snapshot = try await ProjectScanner().scan(root: root, options: .init())
        let model = SwiftSymbolPanelModel(changeStore: ChangeStore(storageDirectory: root.appendingPathComponent("backups")))
        model.mappingJSON = "user mapping"
        await model.generate(snapshot: snapshot, kind: .classes)
        #expect(!model.busy)
        #expect(model.review.candidates.isEmpty)
        #expect(model.review.batchApplicationApproval == nil)
        model.reset()
        #expect(model.mappingJSON == "user mapping")
    }
}
