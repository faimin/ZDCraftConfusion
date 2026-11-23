import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct WorkbenchLogModelTests {
    @Test func exportIsFilteredImmutableSnapshotWithoutRuntimeState() throws {
        let model = WorkbenchModel()
        model.project = URL(fileURLWithPath: "/private/do-not-export-project")
        model.errorMessage = "Bearer do-not-export-token"
        model.logs.append(.scanFailed)
        model.logLevel = .error
        let exported = try model.exportFilteredLogs()
        model.logs.clear()
        let text = String(decoding: exported, as: UTF8.self)
        #expect(text.contains("scanFailed"))
        #expect(!text.contains("ready"))
        #expect(!text.contains("do-not-export"))
        #expect(model.filteredLogs.isEmpty)
    }
}
