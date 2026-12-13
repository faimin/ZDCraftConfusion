import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ConfutionApp

private struct RetryFixture {
    let directory: URL
    let project: URL
    let executable: URL
    let calls: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("failed-retry-\(UUID())")
        project = directory.appendingPathComponent("project")
        executable = directory.appendingPathComponent("fixture-agent")
        calls = directory.appendingPathComponent("calls.txt")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        for name in ["A.m", "B.m", "C.m"] {
            try "int result(void) { return 1; }\n".write(to: project.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try setAgent(succeeds: [])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    }

    func setAgent(succeeds: Set<String>) throws {
        let successfulNames = succeeds.sorted().joined(separator: "|")
        try """
        #!/bin/sh
        cat >/dev/null
        for name in A.m B.m C.m; do
            if test -f "$name"; then
                printf '%s\\n' "$name" >> '\(calls.path)'
                case "$name" in
                    \(successfulNames.isEmpty ? "never-match" : successfulNames))
                        printf 'int result(void) { return 2; }\\n' > "$name"
                        exit 0 ;;
                    *) printf 'fixture failure\\n' >&2; exit 1 ;;
                esac
            fi
        done
        exit 32
        """.write(to: executable, atomically: true, encoding: .utf8)
    }

    @MainActor func state() -> AppState {
        let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
        state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
        let config = APIConfig(name: "Retry fixture", provider: "本机智能体", agentName: "Fixture")
        state.apiConfigs = [config]
        state.activeConfigID = config.id
        state.agents = [DetectedAgent(name: "Fixture", cliPath: executable.path, adapterPath: nil, acpArguments: [], execKind: "codex")]
        state.projectPath = project.path
        state.blacklistRules = []
        return state
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}

@MainActor private func awaitRetry(_ state: AppState) async throws {
    try await waitForRefactorTest(state) { !state.isRunning }
}

@MainActor @Test(.timeLimit(.minutes(1))) func retryAllActuallyRunsAndKeepsFailuresUntilSuccess() async throws {
    let fixture = try RetryFixture()
    defer { fixture.remove() }
    let state = fixture.state()
    state.startRefactor(source: "full")
    try await awaitRetry(state)
    #expect(Set(state.failedFiles) == ["A.m", "B.m", "C.m"])
    state.candidates[fixture.project.appendingPathComponent("Already.m").path] = "existing candidate"
    try fixture.setAgent(succeeds: ["A.m"])
    state.retryFailedFiles()
    #expect(Set(state.failedFiles) == ["A.m", "B.m", "C.m"], "Starting retry must not discard failures")
    try await awaitRetry(state)
    #expect(Set(state.failedFiles) == ["B.m", "C.m"])
    #expect(state.failedFiles.count == 2, "Repeated failures must not be duplicated")
    #expect(state.candidates[fixture.project.appendingPathComponent("A.m").path]?.contains("return 2") == true)
    #expect(state.candidates[fixture.project.appendingPathComponent("Already.m").path] == "existing candidate")
    #expect(try String(contentsOf: fixture.project.appendingPathComponent("A.m"), encoding: .utf8).contains("return 1"))
}

@MainActor @Test(.timeLimit(.minutes(1))) func retrySelectedUsesOriginalProjectAndIgnoresSkipAndGitSelection() async throws {
    let fixture = try RetryFixture()
    defer { fixture.remove() }
    let state = fixture.state()
    let initialized = await ProcessRunner.run(executable: "/usr/bin/git", arguments: ["init", "--quiet", fixture.project.path])
    try #require(initialized.status == 0)
    await state.loadGitChanges(applyRange: false, force: true)
    state.gitSelectedFiles = ["A.m", "B.m", "C.m"]
    state.startRefactor(source: "incremental")
    try await awaitRetry(state)
    state.setFailedFileSelected("B.m", selected: true)
    state.refreshFailedFiles()
    #expect(state.selectedFailedFiles == ["B.m"])
    #expect(Set(state.failedFiles) == ["A.m", "B.m", "C.m"])
    state.projectPath = fixture.directory.appendingPathComponent("other-project").path
    state.skipFiles = 999
    state.gitSelectedFiles = []
    try fixture.setAgent(succeeds: ["B.m"])
    try Data().write(to: fixture.calls)
    state.retrySelectedFailedFiles()
    state.refreshFailedFiles()
    #expect(Set(state.failedFiles) == ["A.m", "B.m", "C.m"])
    try await awaitRetry(state)
    #expect(try String(contentsOf: fixture.calls, encoding: .utf8) == "B.m\n")
    #expect(Set(state.failedFiles) == ["A.m", "C.m"])
    #expect(state.selectedFailedFiles.isEmpty)
    #expect(state.candidates.keys.sorted() == [fixture.project.appendingPathComponent("B.m").path])
    #expect(state.candidateSourceRoot == fixture.project.path)
}

@MainActor @Test(.timeLimit(.minutes(1))) func refreshAndEmptySelectionNeverDiscardOrLaunchFailures() async throws {
    let fixture = try RetryFixture()
    defer { fixture.remove() }
    let state = fixture.state()
    state.startRefactor(source: "full")
    try await awaitRetry(state)
    state.selectAllFailedFiles()
    state.section = .full
    state.fullTab = .execution
    state.refreshCurrentPage()
    #expect(Set(state.selectedFailedFiles) == ["A.m", "B.m", "C.m"])
    #expect(Set(state.failedFiles) == ["A.m", "B.m", "C.m"])
    state.deselectFailedFiles()
    try Data().write(to: fixture.calls)
    state.retrySelectedFailedFiles()
    #expect(!state.isRunning)
    #expect(Set(state.failedFiles) == ["A.m", "B.m", "C.m"])
    #expect(try Data(contentsOf: fixture.calls).isEmpty)
}

@MainActor @Test(.timeLimit(.minutes(1))) func retryDoesNotLoseMissingFilteredOrFailedFiles() async throws {
    let fixture = try RetryFixture()
    defer { fixture.remove() }
    let state = fixture.state()
    state.startRefactor(source: "full")
    try await awaitRetry(state)
    state.selectAllFailedFiles()
    try FileManager.default.removeItem(at: fixture.project.appendingPathComponent("A.m"))
    state.blacklistRules = ["B\\.m$"]
    try fixture.setAgent(succeeds: ["A.m", "B.m"])
    try Data().write(to: fixture.calls)
    state.retrySelectedFailedFiles()
    try await awaitRetry(state)
    #expect(Set(state.failedFiles) == ["A.m", "B.m", "C.m"])
    #expect(state.failedFiles.count == 3)
    #expect(state.selectedFailedFiles == ["A.m", "B.m", "C.m"])
    #expect(try String(contentsOf: fixture.calls, encoding: .utf8) == "C.m\n")
}

@MainActor @Test(.timeLimit(.minutes(1))) func invalidRetryAndPreparationCancellationKeepRecordsAndCandidates() async throws {
    let fixture = try RetryFixture()
    defer { fixture.remove() }
    let state = fixture.state()
    state.startRefactor(source: "full")
    try await awaitRetry(state)
    state.setFailedFileSelected("A.m", selected: true)
    let path = fixture.project.appendingPathComponent("Existing.m").path
    state.candidates[path] = "previous candidate"
    state.activeConfigID = UUID()
    state.retrySelectedFailedFiles()
    #expect(!state.isRunning)
    #expect(Set(state.failedFiles) == ["A.m", "B.m", "C.m"])
    state.activeConfigID = state.apiConfigs[0].id
    try Data().write(to: fixture.calls)
    state.retrySelectedFailedFiles()
    state.stopRun()
    try await awaitRetry(state)
    #expect(Set(state.failedFiles) == ["A.m", "B.m", "C.m"])
    #expect(state.selectedFailedFiles == ["A.m"])
    #expect(state.candidates[path] == "previous candidate")
    #expect(try Data(contentsOf: fixture.calls).isEmpty)
    state.startRefactor(source: "full")
    state.stopRun()
    try await awaitRetry(state)
    #expect(state.failedFiles.count == 3)
    #expect(state.candidates[path] == "previous candidate")
}

@MainActor @Test func failedSelectionAndExplicitClearRespectRunLock() throws {
    let fixture = try RetryFixture()
    defer { fixture.remove() }
    let state = fixture.state()
    state.failedFiles = ["A.m", "B.m"]
    let sourcePath = fixture.project.appendingPathComponent("A.m").path
    let rejectedCode = "int result(void) { return missingSymbol; }\n"
    let backupPath = try FailedRefactorResult.saveBackup(
        code: rejectedCode, sourcePath: sourcePath, root: fixture.project.path
    )
    state.failedRefactorResults[sourcePath] = FailedRefactorResult(
        code: rejectedCode, detail: "fixture build failure", backupPath: backupPath
    )
    state.setFailedFileSelected("A.m", selected: true)
    state.setFailedFileSelected("Unrelated.m", selected: true)
    #expect(state.selectedFailedFiles == ["A.m"])
    state.isRunning = true
    state.clearFailedFiles()
    state.setFailedFileSelected("B.m", selected: true)
    state.deselectFailedFiles()
    #expect(state.selectedFailedFiles == ["A.m"])
    #expect(state.failedFiles == ["A.m", "B.m"])
    #expect(state.failedRefactorResults[sourcePath]?.code == rejectedCode)
    state.isRunning = false
    state.clearFailedFiles()
    #expect(state.failedFiles.isEmpty)
    #expect(state.selectedFailedFiles.isEmpty)
    #expect(state.failedRefactorResults.isEmpty)
    #expect(try String(contentsOfFile: backupPath, encoding: .utf8) == rejectedCode)
}

@MainActor @Test(.timeLimit(.minutes(1))) func retrySeveralFilesKeepsOnlyUnsuccessfulSelections() async throws {
    let fixture = try RetryFixture()
    defer { fixture.remove() }
    let state = fixture.state()
    state.startRefactor(source: "full")
    try await awaitRetry(state)
    state.setFailedFileSelected("A.m", selected: true)
    state.setFailedFileSelected("B.m", selected: true)
    try fixture.setAgent(succeeds: ["A.m"])
    try Data().write(to: fixture.calls)
    state.retrySelectedFailedFiles()
    try await awaitRetry(state)
    let calls = try String(contentsOf: fixture.calls, encoding: .utf8).split(separator: "\n").map(String.init)
    #expect(Set(calls) == ["A.m", "B.m"])
    #expect(calls.count == 2)
    #expect(Set(state.failedFiles) == ["B.m", "C.m"])
    #expect(state.selectedFailedFiles == ["B.m"])
    state.refreshFailedFiles()
    #expect(state.selectedFailedFiles == ["B.m"])
}

@MainActor private final class FailedPanelMeasurement {
    var frame: CGRect = .zero
}

@MainActor @Test func failedPanelKeepsWidthAfterRefreshAndEmptying() throws {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    state.failedFiles = ["Sources/Feature/AnExtremelyLongDirectoryName/AnExtremelyLongFileNameViewController.swift", "Sources/Other/AnotherFile.m"]
    state.setFailedFileSelected(state.failedFiles[0], selected: true)
    let measurement = FailedPanelMeasurement()
    let host = NSHostingView(rootView: FailedFilesPanel(app: state)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { measurement.frame = $0 }
        .padding(12).frame(width: 688, height: 350).background(Color.cfBackground)
        .environment(\.colorScheme, .dark))
    host.frame = NSRect(x: 0, y: 0, width: 688, height: 350)
    func settle() {
        for _ in 0..<6 {
            host.needsLayout = true
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }
    settle()
    let populated = measurement.frame
    #expect(abs(populated.width - 664) < 1)
    state.refreshFailedFiles()
    settle()
    #expect(state.selectedFailedFiles.count == 1)
    #expect(abs(measurement.frame.width - populated.width) < 1)
    let destination = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("shots/failed-retry-panel.png")
    if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: destination)
    } else { Issue.record("Failed to capture native failed-file controls") }
    state.clearFailedFiles()
    settle()
    #expect(abs(measurement.frame.width - populated.width) < 1)
    #expect(abs(measurement.frame.minX - populated.minX) < 1)
}
