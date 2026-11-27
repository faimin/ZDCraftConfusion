import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct PodRenamePanelModelTests {
    @Test func localDirectoryMoveUsesIndependentApprovalAndRestoresAfterAcknowledgedApply() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: storage) }
        try Data("pod 'Kit', :path => 'Kit'\n".utf8).write(to: root.appendingPathComponent("Podfile"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Kit"), withIntermediateDirectories: true)
        try Data("spec\n".utf8).write(to: root.appendingPathComponent("Kit/Kit.podspec"))
        let store = ChangeStore(storageDirectory: storage)
        let model = PodRenamePanelModel(store: store, moveStorageDirectory: storage)
        model.useDirectoryMove = true
        model.oldName = "Kit"
        model.newName = "MovedKit"
        await model.prepare(root: root)
        let approval = try #require(model.moveApproval)
        #expect(model.approval == nil)
        #expect(try Data(contentsOf: root.appendingPathComponent("Podfile")) == Data("pod 'Kit', :path => 'Kit'\n".utf8))
        await model.confirmMove(approval, acknowledgesRisk: false)
        #expect(model.moveTransaction == nil)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Kit/Kit.podspec").path))
        await model.confirmMove(approval, acknowledgesRisk: true)
        let transaction = try #require(model.moveTransaction)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("MovedKit/Kit.podspec").path))
        await model.refreshMoveRecovery()
        #expect(model.moveRecoveryIDs == [transaction])
        try await model.restoreMove(transactionID: transaction)
        #expect(model.moveRecoveryIDs.isEmpty)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Kit/Kit.podspec").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("MovedKit").path))
        await model.prepare(root: root)
        let stale = try #require(model.moveApproval)
        model.reset()
        await model.confirmMove(stale, acknowledgesRisk: true)
        #expect(model.moveApproval == nil)
    }
}
