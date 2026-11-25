import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct WorkbenchHistoryModelTests {
    @Test func historySelectionExposesOnlyMetadataAndRefreshesQuery() async throws {
        let model = WorkbenchModel()
        #expect(model.selectedHistoryJob == nil)
        model.historyQuery = JobHistoryQuery(toolID: "scan", status: "succeeded", projectLabel: "fixture", limit: 10)
        await model.refreshHistory()
        #expect(model.historyError == nil)
        let job = JobRecord(projectRoot: URL(fileURLWithPath: "/private/secret/project"), toolID: "scan", status: .succeeded)
        model.history = [WorkbenchModel.HistoryDetail(job: job)]
        model.selectHistoryJob(WorkbenchModel.HistoryDetail(job: job))
        #expect(model.selectedHistoryJob?.projectLabel == "project")
        #expect(model.selectedHistoryJob?.id == job.id)
        #expect(model.selectedHistoryJob?.projectRoot == nil)
    }

    @Test func selectionRejectsRecordOutsideCurrentHistory() {
        let model = WorkbenchModel()
        let job = JobRecord(projectRoot: URL(fileURLWithPath: "/private/project"), toolID: "scan")
        model.selectHistoryJob(WorkbenchModel.HistoryDetail(job: job))
        #expect(model.selectedHistoryJob == nil)
    }
}
