import Foundation
import Testing
@testable import ConfutionApp

@MainActor @Test func executionLogsKeepOnlyRecentBoundedOutput() {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    for index in 0..<2500 { state.executionLog("entry-\(index) " + String(repeating: "中文abc", count: 30)) }
    #expect(state.logs.count <= 1000)
    #expect(state.executionOutput.utf8.count <= 262144)
    #expect(state.executionOutput.contains("entry-2499"))
    #expect(!state.executionOutput.contains("entry-0 "))
}

@MainActor @Test func oneHugeDiagnosticCannotGrowGlobalLogWithoutLimit() {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.executionLog(String(repeating: "🙂中文", count: 100000) + "LATEST")
    #expect(state.logs.last!.text.utf8.count <= 8192)
    #expect(state.executionOutput.utf8.count <= 262144)
    #expect(state.executionOutput.hasSuffix("LATEST\n"))
    #expect(!state.executionOutput.contains("�"))
}
