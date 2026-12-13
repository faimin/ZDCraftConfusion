import Foundation
import Testing
@testable import ConfutionApp

private func workflowDirectory() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("review-workflow-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

@MainActor @Test func reviewSelectedProtectionDirectoryDeletionPreservesOtherRows() {
    let state = AppState(detectAgents: false)
    state.unprotectedDirs = ["First", "Last"]
    state.unprotectedSelectedDirectory = "First"
    state.removeSelectedUnprotectedDirectory()
    #expect(state.unprotectedDirs == ["Last"])
    #expect(state.unprotectedSelectedDirectory == nil)
    state.removeSelectedUnprotectedDirectory()
    #expect(state.unprotectedDirs == ["Last"])
}

@MainActor @Test func reviewSwiftExportsWriteClassListAndMappings() async throws {
    let root = try workflowDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let state = AppState(detectAgents: false)
    state.swiftClasses = [.init(name: "OriginalClass", file: "Feature.swift")]
    state.swiftMapping = [.init(oldName: "OriginalClass", newName: "UpdatedClass")]
    let classes = root.appendingPathComponent("classes.txt"), mapping = root.appendingPathComponent("mapping.txt")
    await state.exportSwiftList(to: classes)
    await state.exportSwiftMapping(to: mapping)
    #expect(try String(contentsOf: classes, encoding: .utf8) == "OriginalClass\n")
    #expect(try String(contentsOf: mapping, encoding: .utf8) == "OriginalClass=UpdatedClass\n")
    #expect(state.swiftClassFileText == classes.path)
    #expect(state.swiftMappingFileText == mapping.path)
}

@MainActor @Test func reviewOCFileImportUsesNewNamesAndRetainsStateOnInvalidInput() async throws {
    let root = try workflowDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let state = AppState(detectAgents: false)
    state.ocMethods = ["stale"]
    state.ocMapping = [.init(oldName: "stale", newName: "oldMapping")]
    let list = root.appendingPathComponent("methods.txt")
    try "work\n  renderValue  \nwork\n\n".write(to: list, atomically: true, encoding: .utf8)
    await state.importOCMethods(from: list)
    #expect(state.ocMethods == ["work", "renderValue"])
    #expect(state.ocMapping.isEmpty)
    try "[invalid method]".write(to: list, atomically: true, encoding: .utf8)
    await state.importOCMethods(from: list)
    #expect(state.ocMethods == ["work", "renderValue"])
}

@MainActor @Test func reviewIncrementalRangeUsesCachedOrForcedScanAndActualSelection() async throws {
    let root = try workflowDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let initialized = await ProcessRunner.run(executable: "/usr/bin/git", arguments: ["init", "--quiet", root.path])
    #expect(initialized.status == 0)
    for name in ["A.swift", "B.swift", "C.swift"] { try "struct Feature {}".write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8) }
    let state = AppState(detectAgents: false)
    state.projectPath = root.path
    state.gitStartIndex = 1; state.gitEndIndex = 1
    await state.loadGitChanges(applyRange: true, force: false)
    #expect(state.gitSelectedFiles == ["B.swift"])
    try "struct Extra {}".write(to: root.appendingPathComponent("D.swift"), atomically: true, encoding: .utf8)
    state.gitEndIndex = 3
    await state.loadGitChanges(applyRange: true, force: false)
    #expect(state.gitChanged.count == 3)
    await state.loadGitChanges(applyRange: true, force: true)
    #expect(state.gitChanged.count == 4)
    #expect(state.gitSelectedFiles == ["B.swift", "C.swift", "D.swift"])
    state.gitStartIndex = 4; state.gitEndIndex = 1
    await state.loadGitChanges(applyRange: true, force: false)
    #expect(state.gitSelectedFiles.isEmpty)
}

@MainActor @Test func reviewIncrementalStartAppliesEditedRangeWithoutIntermediateButton() async throws {
    let root = try workflowDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    _ = await ProcessRunner.run(executable: "/usr/bin/git", arguments: ["init", "--quiet", root.path])
    for name in ["A.m", "B.m", "C.m"] {
        try "int value(void) { return 1; }".write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    let fixture = root.appendingPathComponent("fixture-agent")
    try """
    #!/bin/sh
    cat >/dev/null
    for file in *.m; do printf 'int value(void) { return 2; }' > "$file"; done
    printf '%s\\n' '{"type":"item.completed","item":{"type":"agent_message","text":"int value(void) { return 2; }"}}'
    """.write(to: fixture, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path)
    let state = AppState(detectAgents: false)
    state.projectPath = root.path; state.blacklistRules = []
    let config = APIConfig(name: "Fixture", provider: "本机智能体", agentName: "Fixture")
    state.apiConfigs = [config]; state.activeConfigID = config.id
    state.agents = [.init(name: "Fixture", cliPath: fixture.path, adapterPath: nil, acpArguments: [], execKind: "codex")]
    state.buildSettings.performsBuildValidation = false
    await state.loadGitChanges(applyRange: false, force: true)
    state.gitStartIndex = 1; state.gitEndIndex = 1
    state.startRefactor(source: "incremental")
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while state.isRunning && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    if state.isRunning { state.stopRun(); Issue.record("Incremental start did not finish") }
    #expect(state.candidates.keys.sorted() == [root.appendingPathComponent("B.m").path], Comment(rawValue: state.executionOutput))
    #expect(state.gitSelectedFiles == ["B.m"])
}

@MainActor @Test(arguments: ["project", "base"])
func reviewIncrementalStartRefreshesChangedGitContext(change: String) async throws {
    let fixtureRoot = try workflowDirectory()
    defer { try? FileManager.default.removeItem(at: fixtureRoot) }
    let first = fixtureRoot.appendingPathComponent("First")
    let second = fixtureRoot.appendingPathComponent("Second")
    for root in [first, second] {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = await ProcessRunner.run(executable: "/usr/bin/git", arguments: ["init", "--quiet", root.path])
        for name in ["A.m", "B.m"] {
            try "int value(void) { return 1; }".write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        _ = await ProcessRunner.run(executable: "/usr/bin/git", arguments: ["-C", root.path, "add", "."])
        let committed = await ProcessRunner.run(executable: "/usr/bin/git", arguments: ["-C", root.path,
            "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "--quiet", "-m", "fixture"])
        try #require(committed.status == 0)
    }
    let firstBase = await ProcessRunner.run(executable: "/usr/bin/git", arguments: ["-C", first.path, "rev-parse", "HEAD"])
    try "int value(void) { return 2; }".write(to: first.appendingPathComponent("A.m"), atomically: true, encoding: .utf8)
    if change == "base" {
        _ = await ProcessRunner.run(executable: "/usr/bin/git", arguments: ["-C", first.path, "add", "."])
        _ = await ProcessRunner.run(executable: "/usr/bin/git", arguments: ["-C", first.path,
            "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "--quiet", "-m", "change A"])
    }
    let secondBase = await ProcessRunner.run(executable: "/usr/bin/git", arguments: ["-C", first.path, "rev-parse", "HEAD"])
    let nextRoot = change == "project" ? second : first
    try "int value(void) { return 3; }".write(to: nextRoot.appendingPathComponent("B.m"), atomically: true, encoding: .utf8)
    if change == "base" {
        _ = await ProcessRunner.run(executable: "/usr/bin/git", arguments: ["-C", first.path, "add", "."])
        _ = await ProcessRunner.run(executable: "/usr/bin/git", arguments: ["-C", first.path,
            "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "--quiet", "-m", "change B"])
    }
    let fixture = fixtureRoot.appendingPathComponent("fixture-agent")
    try """
    #!/bin/sh
    cat >/dev/null
    for file in *.m; do printf 'int value(void) { return 9; }' > "$file"; done
    """.write(to: fixture, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path)
    let state = AppState(detectAgents: false)
    state.projectPath = first.path; state.blacklistRules = []
    state.gitBaseCommit = firstBase.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    state.gitStartIndex = 0; state.gitEndIndex = 0
    await state.loadGitChanges(applyRange: true, force: true)
    try #require(state.gitSelectedFiles == ["A.m"])
    let config = APIConfig(name: "Fixture", provider: "本机智能体", agentName: "Fixture")
    state.apiConfigs = [config]; state.activeConfigID = config.id
    state.agents = [.init(name: "Fixture", cliPath: fixture.path, adapterPath: nil, acpArguments: [], execKind: "codex")]
    state.buildSettings.performsBuildValidation = false
    if change == "project" { state.projectPath = second.path }
    else { state.gitBaseCommit = secondBase.stdout.trimmingCharacters(in: .whitespacesAndNewlines) }
    state.startRefactor(source: "incremental")
    let deadline = ContinuousClock.now.advanced(by: .seconds(10))
    while state.isRunning && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    if state.isRunning { state.stopRun(); Issue.record("Incremental context refresh did not finish") }
    #expect(state.gitSelectedFiles == ["B.m"], Comment(rawValue: state.executionOutput))
    #expect(state.candidates.keys.sorted() == [nextRoot.appendingPathComponent("B.m").path], Comment(rawValue: state.executionOutput))
}
