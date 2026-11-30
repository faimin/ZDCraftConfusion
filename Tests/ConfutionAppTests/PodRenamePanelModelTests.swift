import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct PodRenamePanelModelTests {
    @Test(arguments: ["source", "destination", "mode"])
    func editingConfigurationRevokesPreparedMove(field: String) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = fixture.model()
        await model.prepare(root: fixture.root)
        let stale = try #require(model.moveApproval)
        switch field {
        case "source": model.oldName = "Other"
        case "destination": model.newName = "Other"
        default: model.useDirectoryMove = false
        }
        #expect(model.moveApproval == nil)
        await model.confirmMove(stale, acknowledgesRisk: true)
        #expect(model.moveTransaction == nil)
        #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("Kit").path))
    }

    private struct Fixture {
        let root: URL
        let storage: URL
        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            storage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root.appendingPathComponent("Kit"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
            try Data("pod 'Kit', :path => 'Kit'\n".utf8).write(to: root.appendingPathComponent("Podfile"))
            try Data("spec\n".utf8).write(to: root.appendingPathComponent("Kit/Kit.podspec"))
        }
        @MainActor func model() -> PodRenamePanelModel {
            let model = PodRenamePanelModel(store: ChangeStore(storageDirectory: storage), moveStorageDirectory: storage)
            model.useDirectoryMove = true
            model.oldName = "Kit"
            model.newName = "MovedKit"
            return model
        }
        func remove() {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: storage)
        }
    }

    @Test func recoveryRequiresSelectedRootAndExplicitAcknowledgement() async throws {
        let fixture = try Fixture()
        let other = try Fixture()
        defer { fixture.remove(); other.remove() }
        let model = fixture.model()
        await model.prepare(root: fixture.root)
        await model.confirmMove(try #require(model.moveApproval), acknowledgesRisk: true)
        let id = try #require(model.moveTransaction)
        await model.reviewMoveRecovery(transactionID: id, root: other.root)
        #expect(model.moveRecoveryApproval == nil)
        await model.reviewMoveRecovery(transactionID: id, root: fixture.root)
        let review = try #require(model.moveRecoveryApproval)
        #expect(review.id == id)
        #expect(review.source == "Kit")
        #expect(review.destination == "MovedKit")
        await model.confirmMoveRecovery(review, acknowledgesRisk: false)
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("Kit").path))
        model.reset()
        await model.confirmMoveRecovery(review, acknowledgesRisk: true)
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("Kit").path))
        await model.reviewMoveRecovery(transactionID: id, root: fixture.root)
        await model.confirmMoveRecovery(try #require(model.moveRecoveryApproval), acknowledgesRisk: true)
        #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("Kit/Kit.podspec").path))
        #expect(model.moveRecoveryIDs.isEmpty)
    }

    @Test func failedRecoveryDiscoveryClearsStaleTransactions() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = fixture.model()
        await model.prepare(root: fixture.root)
        await model.confirmMove(try #require(model.moveApproval), acknowledgesRisk: true)
        let id = try #require(model.moveTransaction)
        await model.refreshMoveRecovery()
        #expect(model.moveRecoveryIDs == [id])
        try Data("invalid journal".utf8).write(to: fixture.storage.appendingPathComponent(id.uuidString + ".json"))
        await model.refreshMoveRecovery()
        #expect(model.moveRecoveryIDs.isEmpty)
        #expect(!model.busy)
    }

    @Test func busyRecoveryDoesNotStartAnotherOperation() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let model = fixture.model()
        await model.prepare(root: fixture.root)
        await model.confirmMove(try #require(model.moveApproval), acknowledgesRisk: true)
        let id = try #require(model.moveTransaction)
        await model.reviewMoveRecovery(transactionID: id, root: fixture.root)
        let review = try #require(model.moveRecoveryApproval)
        model.busy = true
        await model.confirmMoveRecovery(review, acknowledgesRisk: true)
        await model.reviewMoveRecovery(transactionID: id, root: fixture.root)
        await model.refreshMoveRecovery()
        #expect(model.moveRecoveryApproval == review)
        #expect(model.busy)
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("Kit").path))
    }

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
        await model.reviewMoveRecovery(transactionID: transaction, root: root)
        await model.confirmMoveRecovery(try #require(model.moveRecoveryApproval), acknowledgesRisk: true)
        #expect(model.moveRecoveryIDs.isEmpty)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Kit/Kit.podspec").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("MovedKit").path))
        await model.prepare(root: root)
        let stale = try #require(model.moveApproval)
        model.reset()
        await model.confirmMove(stale, acknowledgesRisk: true)
        #expect(model.moveApproval == nil)
    }

    @Test func logicalRenameOffersReviewedPodspecFileRenameWithRecovery() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: storage) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Kit"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        try Data("pod 'Kit', :path => 'Kit'\n".utf8).write(to: root.appendingPathComponent("Podfile"))
        try Data("Pod::Spec.new do |s|\n  s.name = 'Kit'\nend\n".utf8).write(to: root.appendingPathComponent("Kit/Kit.podspec"))
        let model = PodRenamePanelModel(store: ChangeStore(storageDirectory: storage.appendingPathComponent("changes")), moveStorageDirectory: storage)
        model.oldName = "Kit"
        model.newName = "NewKit"
        #expect(model.pendingSpecRename == nil)
        await model.prepare(root: root)
        await model.confirm(try #require(model.approval))
        let pendingRename = try #require(model.pendingSpecRename)
        #expect(pendingRename.localPath == "Kit")
        // The approval sheet's onDismiss calls reset() after a successful apply; the follow-up must survive.
        model.reset()
        #expect(model.pendingSpecRename == pendingRename)
        await model.prepareSpecRename(root: root)
        let review = try #require(model.moveApproval)
        #expect(review.destination == "Kit/NewKit.podspec")
        await model.confirmMove(review, acknowledgesRisk: false)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Kit/Kit.podspec").path))
        await model.confirmMove(review, acknowledgesRisk: true)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Kit/NewKit.podspec").path))
        #expect(model.pendingSpecRename == nil)
        let id = try #require(model.moveTransaction)
        await model.refreshMoveRecovery()
        #expect(model.moveRecoveryIDs == [id])
        await model.reviewMoveRecovery(transactionID: id, root: root)
        await model.confirmMoveRecovery(try #require(model.moveRecoveryApproval), acknowledgesRisk: true)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Kit/Kit.podspec").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Kit/NewKit.podspec").path))
    }

    @Test func editingNamesDropsPendingPodspecRenameOffer() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: storage) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Kit"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        try Data("pod 'Kit', :path => 'Kit'\n".utf8).write(to: root.appendingPathComponent("Podfile"))
        try Data("Pod::Spec.new do |s|\n  s.name = 'Kit'\nend\n".utf8).write(to: root.appendingPathComponent("Kit/Kit.podspec"))
        let model = PodRenamePanelModel(store: ChangeStore(storageDirectory: storage.appendingPathComponent("changes")), moveStorageDirectory: storage)
        model.oldName = "Kit"
        model.newName = "NewKit"
        await model.prepare(root: root)
        await model.confirm(try #require(model.approval))
        #expect(model.pendingSpecRename != nil)
        model.newName = "Other"
        #expect(model.pendingSpecRename == nil)
    }
}
