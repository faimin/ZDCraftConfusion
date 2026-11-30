import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct WorkbenchHistoryModelTests {
    @Test func brokenPodJournalCannotHideHealthyFileRecovery() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("project")
        let moves = base.appendingPathComponent("PodMoves")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: moves, withIntermediateDirectories: true)
        let original = Data("original".utf8)
        try original.write(to: root.appendingPathComponent("A.swift"))
        let model = WorkbenchModel(storageDirectory: base, podMoveStorageDirectory: moves)
        let id = try await model.changes.apply(ChangeSet(projectRoot: root, replacements: [
            FileReplacement(relativePath: "A.swift", expectedOriginalSHA256: FileDigest.sha256(original), replacement: Data("changed".utf8))
        ]))
        try Data("broken".utf8).write(to: moves.appendingPathComponent(UUID().uuidString + ".json"))
        await model.refreshRecovery()
        #expect(model.transactions == [id])
        #expect(model.podMoveRecoveries.isEmpty)
        #expect(model.errorMessage != nil)
        try await model.changes.restore(transactionID: id)
        #expect(try Data(contentsOf: root.appendingPathComponent("A.swift")) == original)
    }

    @Test func recoveryRefreshDiscoversIndependentPodMoveJournals() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = base.appendingPathComponent("project")
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Kit"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: base.appendingPathComponent("PodMoves"), withIntermediateDirectories: true)
        try Data("pod 'Kit', :path => 'Kit'\n".utf8).write(to: root.appendingPathComponent("Podfile"))
        try Data("spec\n".utf8).write(to: root.appendingPathComponent("Kit/Kit.podspec"))
        let tool = PodPathMoveTool(storageDirectory: base.appendingPathComponent("PodMoves"))
        let approval = try await tool.prepare(root: root, source: "Kit", destination: "MovedKit")
        let transaction = try await tool.confirm(id: approval.id)
        let model = WorkbenchModel(storageDirectory: base, podMoveStorageDirectory: base.appendingPathComponent("PodMoves"))
        await model.refreshRecovery()
        let summary = try #require(model.podMoveRecoveries.first)
        #expect(summary.id == transaction)
        #expect(summary.root == root.standardizedFileURL)
        #expect(summary.source == "Kit")
        #expect(summary.destination == "MovedKit")
        await model.reviewPodMove(summary)
        let review = try #require(model.podMoveRecoveryApproval)
        #expect(review.id == transaction)
        await model.confirmPodMoveRecovery(review, acknowledgesRisk: true)
        #expect(model.podMoveRecoveries.isEmpty)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Kit/Kit.podspec").path))
    }

    @Test func recoveryRefreshReconcilesSelectionAndKeepsCorruptionWarning() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let jobs = JobStore(directory: base.appendingPathComponent("jobs"))
        let job = JobRecord(projectRoot: base.appendingPathComponent("project"), toolID: "scan", status: .succeeded)
        try await jobs.save(job)
        try Data("broken".utf8).write(to: base.appendingPathComponent("jobs/\(UUID()).json"))
        let model = WorkbenchModel(storageDirectory: base)
        await model.refreshHistory()
        model.selectHistoryJob(model.history.first)
        #expect(model.selectedHistoryJob?.id == job.id)
        model.historyQuery = JobHistoryQuery(status: "failed")
        await model.refreshRecovery()
        #expect(model.history.isEmpty)
        #expect(model.selectedHistoryJob == nil)
        #expect(model.historyError != nil)
    }

    @Test func selectionUsesCurrentStoredMetadataRatherThanSuppliedCopy() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let model = WorkbenchModel(storageDirectory: base)
        let job = JobRecord(projectRoot: base.appendingPathComponent("actual"), toolID: "scan")
        let altered = JobRecord(id: job.id, projectRoot: base.appendingPathComponent("forged"), toolID: "different")
        model.history = [.init(job: job)]
        model.selectHistoryJob(.init(job: altered))
        #expect(model.selectedHistoryJob?.projectLabel == "actual")
        #expect(model.selectedHistoryJob?.toolID == "scan")
    }

    @Test func failedQueryClearsOldRowsAndSelectionWithoutLeakingStoragePath() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = JobStore(directory: base.appendingPathComponent("jobs"))
        try await store.save(JobRecord(projectRoot: base.appendingPathComponent("fixture"), toolID: "scan"))
        let model = WorkbenchModel(storageDirectory: base)
        await model.refreshHistory()
        model.selectHistoryJob(model.history.first)
        model.historyQuery = JobHistoryQuery(limit: 0)
        await model.refreshHistory()
        #expect(model.history.isEmpty)
        #expect(model.selectedHistoryJob == nil)
        #expect(model.historyError != nil)
        #expect(!(model.historyError ?? "").contains(base.path))
    }
    @Test func historySelectionExposesOnlyMetadataAndRefreshesQuery() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let model = WorkbenchModel(storageDirectory: base)
        #expect(model.selectedHistoryJob == nil)
        model.historyQuery = JobHistoryQuery(toolID: "scan", status: "succeeded", projectLabel: "fixture", limit: 10)
        await model.refreshHistory()
        #expect(model.historyError == nil)
        let job = JobRecord(projectRoot: URL(fileURLWithPath: "/private/secret/project"), toolID: "scan", status: .succeeded)
        model.history = [WorkbenchModel.HistoryDetail(job: job)]
        model.selectHistoryJob(WorkbenchModel.HistoryDetail(job: job))
        #expect(model.selectedHistoryJob?.projectLabel == "project")
        #expect(model.selectedHistoryJob?.id == job.id)
        #expect(!String(describing: model.selectedHistoryJob).contains("/private/secret"))
    }

    @Test func selectionRejectsRecordOutsideCurrentHistory() {
        let model = WorkbenchModel()
        let job = JobRecord(projectRoot: URL(fileURLWithPath: "/private/project"), toolID: "scan")
        model.selectHistoryJob(WorkbenchModel.HistoryDetail(job: job))
        #expect(model.selectedHistoryJob == nil)
    }
}
