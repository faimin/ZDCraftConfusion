import Foundation
import SwiftUI
import Testing
@testable import ConfutionApp

@MainActor @Test func successfulApplicationRemovesFailedHistoryAndKeepsCodeSwitchBackup() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("retry-switch-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("Feature.swift")
    try "let original = 1".write(to: source, atomically: true, encoding: .utf8)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.projectPath = root.path
    state.candidateSourceRoot = root.path
    state.failedSourceRoot = root.path
    state.buildSettings.workingDirectory = root.path
    state.buildSettings.customCommand = "if /usr/bin/grep -q missingSymbol Feature.swift; then exit 65; fi"
    let files = [SourceFileRef(relativePath: "Feature.swift", absolutePath: source.path, size: 0)]
    await state.runPerFileRefactor(config: APIConfig(name: "fixture"), files: files, root: root.path) { _, _, _ in
        "```swift\nlet rejected = missingSymbol\n```"
    }
    #expect(state.failedFiles == ["Feature.swift"])
    let failedBackup = try #require(state.failedRefactorResults[source.path]?.backupPath)
    let earlierRetry = try FailedRefactorResult.saveBackup(code: "let rejectedAgain = missingSymbol", sourcePath: source.path, root: root.path)
    await state.runPerFileRefactor(config: APIConfig(name: "fixture"), files: files, root: root.path) { _, _, _ in
        "```swift\nlet repaired = 2\n```"
    }
    #expect(state.failedFiles.isEmpty)
    #expect(state.candidates[source.path] == "let repaired = 2")
    #expect(FileManager.default.fileExists(atPath: failedBackup))
    state.applyReviewedCandidates(paths: [source.path], expectedCandidates: state.candidates,
        originals: [source.path: Data("let original = 1".utf8)])
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(state.candidates.isEmpty)
    #expect(try String(contentsOf: source, encoding: .utf8) == "let repaired = 2")
    if ProcessInfo.processInfo.environment["CONFUTION_RETRY_SWITCH_SHOTS"] == "1" {
        let appRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let panel = CodeSwitchPanel(root: root.path, isRunning: false, onLog: { _ in }) { _, _, _, _ in }
        try await renderReviewArtifact(panel.padding(16), size: .init(width: 730, height: 350),
            to: appRoot.appendingPathComponent("shots/retry-switch-review.png"))
    }
    for expected in ["let original = 1", "let repaired = 2"] {
        let entries = try CodeSwitchService.scan(root: root.path)
        #expect(entries.first?.issue == nil)
        state.performCodeSwitch(root: root.path, entries: entries, paths: [source.path], direction: .auto)
        while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        #expect(try String(contentsOf: source, encoding: .utf8) == expected)
        #expect(!FileManager.default.fileExists(atPath: failedBackup))
        #expect(!FileManager.default.fileExists(atPath: earlierRetry))
    }
    #expect(try String(contentsOfFile: source.path + ".confution-bak", encoding: .utf8) == "let original = 1")
}

@MainActor @Test func failureCleanupPreservesForeignModifiedAndOtherSourceBackups() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("Feature.swift")
    let other = root.appendingPathComponent("Other.swift")
    try "original".write(to: source, atomically: true, encoding: .utf8)
    try "other".write(to: other, atomically: true, encoding: .utf8)
    try "foreign".write(toFile: source.path + ".bak", atomically: true, encoding: .utf8)
    let owned = try FailedRefactorResult.saveBackup(code: "failed", sourcePath: source.path, root: root.path)
    let modified = try FailedRefactorResult.saveBackup(code: "failed2", sourcePath: source.path, root: root.path)
    let unrelated = try FailedRefactorResult.saveBackup(code: "other failed", sourcePath: other.path, root: root.path)
    let linked = try FailedRefactorResult.saveBackup(code: "symlink protected", sourcePath: source.path, root: root.path)
    try FileManager.default.removeItem(atPath: linked)
    try FileManager.default.createSymbolicLink(atPath: linked, withDestinationPath: other.path)
    let linkedReceipt = try FailedRefactorResult.saveBackup(code: "receipt protected", sourcePath: source.path, root: root.path)
    let receiptPath = linkedReceipt + ".confution-failure.json"
    let copiedReceipt = root.appendingPathComponent("receipt-copy.json")
    try FileManager.default.moveItem(atPath: receiptPath, toPath: copiedReceipt.path)
    try FileManager.default.createSymbolicLink(atPath: receiptPath, withDestinationPath: copiedReceipt.path)
    try "manually edited".write(toFile: modified, atomically: true, encoding: .utf8)
    // No session state is supplied: ownership must survive an app restart.
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.projectPath = root.path
    state.candidateSourceRoot = root.path
    state.candidates[source.path] = "accepted"
    state.applyReviewedCandidates(paths: [source.path], expectedCandidates: state.candidates,
        originals: [source.path: Data("original".utf8)])
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(try String(contentsOf: source, encoding: .utf8) == "accepted")
    #expect(!FileManager.default.fileExists(atPath: owned))
    #expect(try String(contentsOfFile: modified, encoding: .utf8) == "manually edited")
    #expect(try String(contentsOfFile: unrelated, encoding: .utf8) == "other failed")
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: linked) == other.path)
    #expect(try String(contentsOfFile: linkedReceipt, encoding: .utf8) == "receipt protected")
    #expect(try String(contentsOfFile: source.path + ".bak", encoding: .utf8) == "foreign")
    #expect(try String(contentsOfFile: source.path + ".confution-bak", encoding: .utf8) == "original")
}

/// Catches dropping a generated result when the actual build rejects it.
/// Uses the real generation/validation pipeline and a deterministic local build.
@MainActor @Test func buildFailureKeepsRefactoredBackupAndContinuesWithNextFile() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("build-failure-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let first = root.appendingPathComponent("First.swift")
    let second = root.appendingPathComponent("Second.swift")
    try "let originalFirst = 1".write(to: first, atomically: true, encoding: .utf8)
    try "let originalSecond = 2".write(to: second, atomically: true, encoding: .utf8)
    let files = [SourceFileRef(relativePath: "First.swift", absolutePath: first.path, size: 0),
                 SourceFileRef(relativePath: "Second.swift", absolutePath: second.path, size: 0)]
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.projectPath = root.path
    state.candidateSourceRoot = root.path
    state.failedSourceRoot = root.path
    state.buildSettings.workingDirectory = root.path
    state.buildSettings.customCommand = "if /usr/bin/grep -q missingSymbol First.swift; then printf 'semantic error' >&2; exit 65; fi"
    var config = APIConfig(name: "fixture")
    config.concurrentLimit = 1
    await state.runPerFileRefactor(config: config, files: files, root: root.path) { file, _, _ in
        "```swift\n" + (file.relativePath == "First.swift" ? "let refactoredFirst = missingSymbol" : "let refactoredSecond = 3") + "\n```"
    }
    #expect(state.failedFiles == ["First.swift"])
    #expect(state.candidates[first.path] == nil)
    #expect(state.candidates[second.path] == "let refactoredSecond = 3")
    #expect(try String(contentsOf: first, encoding: .utf8) == "let originalFirst = 1")
    #expect(try String(contentsOf: second, encoding: .utf8) == "let originalSecond = 2")
    #expect(FileManager.default.fileExists(atPath: first.path + ".bak"))
    if FileManager.default.fileExists(atPath: first.path + ".bak") {
        #expect(try String(contentsOfFile: first.path + ".bak", encoding: .utf8) == "let refactoredFirst = missingSymbol")
    }
    #expect(state.executionOutput.contains(".bak"))
    #expect(state.failedRefactorResults[first.path]?.code == "let refactoredFirst = missingSymbol")
    #expect(state.failedRefactorResults[first.path]?.backupPath == first.path + ".bak")
    state.refreshFailedFiles()
    #expect(state.failedRefactorResults[first.path] != nil)
    if ProcessInfo.processInfo.environment["CONFUTION_BUILD_FAILURE_SHOTS"] == "1" {
        let appRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let shots = appRoot.appendingPathComponent("shots")
        try await renderReviewArtifact(FailedFilesPanel(app: state).padding(16),
            size: .init(width: 730, height: 350), to: shots.appendingPathComponent("build-failure-list.png"))
        try await renderReviewArtifact(CandidateReviewView(candidates: [first.path: "let refactoredFirst = missingSymbol"],
            root: root.path, isRunning: false, readOnly: true) { _, _ in Issue.record("只读失败结果不得应用") },
            size: .init(width: 1000, height: 680), to: shots.appendingPathComponent("build-failure-diff.png"))
    }
    await state.runPerFileRefactor(config: config, files: [files[0]], root: root.path) { _, _, _ in
        "```swift\nlet repairedFirst = 4\n```"
    }
    #expect(state.failedFiles.isEmpty)
    #expect(state.failedRefactorResults[first.path] == nil)
    #expect(state.candidates[first.path] == "let repairedFirst = 4")
    // A later retry must not erase the previously rejected model output.
    #expect(try String(contentsOfFile: first.path + ".bak", encoding: .utf8) == "let refactoredFirst = missingSymbol")
}

@MainActor @Test func unsavableFailedResultStaysAvailableForReviewWithoutClaimingBackup() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("build-failure-readonly-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        try? FileManager.default.removeItem(at: root)
    }
    let source = root.appendingPathComponent("File.swift")
    try "let original = 1".write(to: source, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.workingDirectory = root.path
    state.buildSettings.customCommand = "exit 65"
    await state.runPerFileRefactor(config: APIConfig(name: "fixture"), files: [
        .init(relativePath: "File.swift", absolutePath: source.path, size: 0)
    ], root: root.path) { _, _, _ in "```swift\nlet rejected = 2\n```" }
    #expect(state.failedFiles == ["File.swift"])
    #expect(state.candidates.isEmpty)
    #expect(state.failedRefactorResults[source.path]?.code == "let rejected = 2")
    #expect(state.failedRefactorResults[source.path]?.backupPath == nil)
    #expect(state.executionOutput.contains("备份未能保存"))
    #expect(!FileManager.default.fileExists(atPath: source.path + ".bak"))
    #expect(try String(contentsOf: source, encoding: .utf8) == "let original = 1")
}

@Test func failedResultBackupDoesNotOverwriteExistingOrSymlinkedBackups() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("build-failure-backup-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let source = root.appendingPathComponent("File.swift")
    let backup = root.appendingPathComponent("File.swift.bak")
    try "let original = 1".write(to: source, atomically: true, encoding: .utf8)
    try "prior backup".write(to: backup, atomically: true, encoding: .utf8)
    let saved = try FailedRefactorResult.saveBackup(code: "let rejected = 2", sourcePath: source.path, root: root.path)
    #expect(saved != backup.path)
    #expect(saved.hasSuffix(".bak"))
    #expect(try String(contentsOfFile: saved, encoding: .utf8) == "let rejected = 2")
    #expect(try String(contentsOf: backup, encoding: .utf8) == "prior backup")
    try FileManager.default.removeItem(at: backup)
    try FileManager.default.createSymbolicLink(at: backup, withDestinationURL: source)
    let next = try FailedRefactorResult.saveBackup(code: "let rejectedAgain = 3", sourcePath: source.path, root: root.path)
    #expect(next != backup.path)
    #expect(try String(contentsOf: source, encoding: .utf8) == "let original = 1")
}

@Test func failedResultCannotSaveOutsideSelectedProject() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("build-failure-root-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let outside = root.appendingPathComponent("Outside.swift")
    try "let original = 1".write(to: outside, atomically: true, encoding: .utf8)
    let project = root.appendingPathComponent("Project")
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    let link = project.appendingPathComponent("Linked.swift")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
    #expect(throws: (any Error).self) {
        try FailedRefactorResult.saveBackup(code: "let changed = 2", sourcePath: link.path, root: project.path)
    }
    #expect(!FileManager.default.fileExists(atPath: outside.path + ".bak"))
    #expect(!FileManager.default.fileExists(atPath: link.path + ".bak"))
    #expect(try String(contentsOf: outside, encoding: .utf8) == "let original = 1")
}

@MainActor @Test func cancelledGenerationDoesNotCreateFailedResultOrBackup() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("build-failure-cancel-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let source = root.appendingPathComponent("File.swift")
    try "let original = 1".write(to: source, atomically: true, encoding: .utf8)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    await state.runPerFileRefactor(config: APIConfig(name: "fixture"), files: [
        .init(relativePath: "File.swift", absolutePath: source.path, size: 0)
    ], root: root.path) { _, _, _ in throw CancellationError() }
    #expect(state.failedRefactorResults.isEmpty)
    #expect(state.failedFiles.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: source.path + ".bak"))
}
