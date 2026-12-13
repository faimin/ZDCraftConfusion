import Foundation
import Testing
@testable import ConfutionApp

@MainActor @Test func independentHeadlessAppStatesDoNotSharePendingCompilationRecovery() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("compiler-isolation-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let first = root.appendingPathComponent("First.swift")
    let second = root.appendingPathComponent("Second.swift")
    try "first original".write(to: first, atomically: true, encoding: .utf8)
    try "second original".write(to: second, atomically: true, encoding: .utf8)
    let conflicted = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    conflicted.candidateSourceRoot = root.path
    conflicted.candidates = [first.path: "first candidate"]
    conflicted.buildSettings.customCommand = "printf 'external edit' > First.swift"
    conflicted.buildSettings.workingDirectory = root.path
    conflicted.validateCandidateBuild()
    while conflicted.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(try String(contentsOf: first, encoding: .utf8) == "external edit")
    #expect(conflicted.candidateBuildStatus.contains("其他程序修改"))

    let independent = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    independent.candidateSourceRoot = root.path
    independent.candidates = [second.path: "second candidate"]
    independent.buildSettings.customCommand = "printf ran > second-build-ran"
    independent.buildSettings.workingDirectory = root.path
    independent.validateCandidateBuild()
    while independent.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("second-build-ran").path))
    #expect(independent.candidateBuildStatus.contains("通过"))
    #expect(try String(contentsOf: second, encoding: .utf8) == "second original")
}
