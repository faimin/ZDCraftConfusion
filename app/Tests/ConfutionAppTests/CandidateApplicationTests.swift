import Foundation
import Testing
@testable import ConfutionApp

@MainActor @Test func reviewedCandidateRejectsChangesSincePreview() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("review-apply-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("Feature.m")
    try Data("old".utf8).write(to: file)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.candidateSourceRoot = root.path
    state.candidates = [file.path: "new"]
    state.buildSettings.customCommand = "/usr/bin/true"
    try Data("external edit".utf8).write(to: file)
    state.applyReviewedCandidates(paths: [file.path], expectedCandidates: [file.path: "new"], originals: [file.path: Data("old".utf8)])
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(try String(contentsOf: file, encoding: .utf8) == "external edit")
    #expect(state.candidates[file.path] == "new")
}

@MainActor @Test func selectedCandidateBuildsBeforeApplyingAndKeepsOthers() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("review-build-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let a = root.appendingPathComponent("A.m"), b = root.appendingPathComponent("B.m")
    try Data("old A".utf8).write(to: a); try Data("old B".utf8).write(to: b)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.candidateSourceRoot = root.path
    state.candidates = [a.path: "new A", b.path: "new B"]
    state.buildSettings.customCommand = "test \"$(cat A.m)\" = 'new A' && test \"$(cat B.m)\" = 'old B'"
    state.applyReviewedCandidates(paths: [a.path], expectedCandidates: state.candidates, originals: [a.path: Data("old A".utf8)])
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(try String(contentsOf: a, encoding: .utf8) == "new A")
    #expect(try String(contentsOf: b, encoding: .utf8) == "old B")
    #expect(state.candidates == [b.path: "new B"])
    #expect(try String(contentsOfFile: a.path + ConfutionConstants.backupSuffix, encoding: .utf8) == "old A")
    state.buildSettings.customCommand = "/usr/bin/false"
    state.applyReviewedCandidates(paths: [b.path], expectedCandidates: state.candidates, originals: [b.path: Data("old B".utf8)])
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(try String(contentsOf: b, encoding: .utf8) == "old B")
    #expect(state.candidates[b.path] == "new B")
}

@MainActor @Test func candidateApplicationReportsOutputWriteFailure() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("review-write-failure-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("A.m"), output = root.appendingPathComponent("not-a-directory")
    try Data("old".utf8).write(to: file)
    try Data("block output".utf8).write(to: output)
    let history = try FailedRefactorResult.saveBackup(code: "rejected", sourcePath: file.path, root: root.path)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.candidateSourceRoot = root.path; state.candidates = [file.path: "new"]
    state.buildSettings.customCommand = "/usr/bin/true"
    state.candidateOutputUseMainDirectory = false; state.candidateOutputDirectory = output.path
    state.applyReviewedCandidates(paths: [file.path], expectedCandidates: state.candidates, originals: [file.path: Data("old".utf8)])
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(state.currentStatusText.contains("未应用"))
    #expect(state.executionOutput.contains("写入"))
    #expect(state.candidates.count == 1)
    #expect(try Data(contentsOf: file) == Data("old".utf8))
    #expect(try String(contentsOfFile: history, encoding: .utf8) == "rejected")
}
