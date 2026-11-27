import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct SwiftSymbolPanelModelTests {
    @Test func resetDuringContextPreparationRejectsLateApprovalAndPreservesNewStatus() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: storage) }
        let source = "@interface E\n- (int)answer;\n@end\n@implementation E\n- (int)answer { return 42; }\n@end\n"
        try Data(source.utf8).write(to: root.appendingPathComponent("A.m"))
        let snapshot = try await ProjectScanner().scan(root: root)
        let store = ChangeStore(storageDirectory: storage)
        let gate = ObjectiveCContextApplication(store: store)
        let barrier = NativeContextApprovalBarrier()
        let model = SwiftSymbolPanelModel(changeStore: store, contextApplication: gate, prepareContext: { snapshot, candidates in
            let approval = try await gate.prepare(snapshot: snapshot, candidates: candidates)
            await barrier.hold(approval)
            return approval
        })
        model.useObjectiveC = true; model.useObjectiveCContext = true
        await model.generate(snapshot: snapshot, kind: .methods)
        #expect(model.review.candidates.count == 1)
        let task = Task { await model.prepareContextApplication() }
        let approval = await barrier.waitForApproval()
        model.reset()
        model.status = "new state"
        await barrier.resume()
        await task.value
        #expect(model.contextApproval == nil)
        #expect(model.review.candidates.isEmpty)
        #expect(!model.busy)
        #expect(model.status == "new state")
        await #expect(throws: ProviderError.invalidConfiguration) { try await gate.confirm(id: approval.id) }
        #expect(try Data(contentsOf: root.appendingPathComponent("A.m")) == Data(source.utf8))
        #expect(try await store.pendingTransactions().isEmpty)
    }

    @Test func closedContextUsesIndependentReviewAndAcknowledgedApplication() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: storage) }
        for (path, text) in [
            "A.h": "@interface Engine\n- (int)answer;\n@end\n",
            "A.m": "#import \"A.h\"\n@implementation Engine\n- (int)answer { return 42; }\n@end\n",
            "Use.m": "#import \"A.h\"\nint use(Engine *e) { return [e answer]; }\n"
        ] { try Data(text.utf8).write(to: root.appendingPathComponent(path)) }
        let snapshot = try await ProjectScanner().scan(root: root)
        let store = ChangeStore(storageDirectory: storage)
        let model = SwiftSymbolPanelModel(changeStore: store)
        model.useObjectiveC = true
        model.useObjectiveCContext = true
        await model.generate(snapshot: snapshot, kind: .methods)
        #expect(model.review.candidates.count == 3)
        #expect(model.review.batchApplicationApproval == nil)
        await model.prepareContextApplication()
        let approval = try #require(model.contextApproval)
        #expect(approval.previews.count == 3)
        await model.confirmContextApplication(approval, acknowledgesRisk: false)
        #expect(model.review.lastAppliedTransaction == nil)
        for file in snapshot.files {
            #expect(FileDigest.sha256(try Data(contentsOf: root.appendingPathComponent(file.relativePath))) == file.sha256)
        }
        await model.confirmContextApplication(approval, acknowledgesRisk: true)
        let id = try #require(model.review.lastAppliedTransaction)
        try await store.restore(transactionID: id)
        await model.prepareContextApplication()
        let changed = try #require(model.contextApproval)
        let caller = root.appendingPathComponent("Use.m")
        let callerBytes = try Data(contentsOf: caller)
        try Data("#import \"A.h\"\nint use(Engine *e) { return 0; }\n".utf8).write(to: caller)
        await model.confirmContextApplication(changed, acknowledgesRisk: true)
        #expect(model.contextApproval == nil)
        #expect(try await store.pendingTransactions().isEmpty)
        for file in snapshot.files where file.relativePath != "Use.m" {
            #expect(FileDigest.sha256(try Data(contentsOf: root.appendingPathComponent(file.relativePath))) == file.sha256)
        }
        try callerBytes.write(to: caller)
        await model.prepareContextApplication()
        let stale = try #require(model.contextApproval)
        model.reset()
        await model.confirmContextApplication(stale, acknowledgesRisk: true)
        #expect(model.contextApproval == nil)
        for file in snapshot.files {
            #expect(FileDigest.sha256(try Data(contentsOf: root.appendingPathComponent(file.relativePath))) == file.sha256)
        }
    }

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

private actor NativeContextApprovalBarrier {
    private var approval: BatchCandidateApplicationApproval?
    private var waiter: CheckedContinuation<BatchCandidateApplicationApproval, Never>?
    private var release: CheckedContinuation<Void, Never>?

    func hold(_ value: BatchCandidateApplicationApproval) async {
        await withCheckedContinuation { continuation in
            release = continuation
            approval = value
            waiter?.resume(returning: value); waiter = nil
        }
    }
    func waitForApproval() async -> BatchCandidateApplicationApproval {
        if let approval { return approval }
        return await withCheckedContinuation { waiter = $0 }
    }
    func resume() { release?.resume(); release = nil }
}
