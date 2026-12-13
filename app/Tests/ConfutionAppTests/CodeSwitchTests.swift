import Foundation
import Testing
@testable import ConfutionApp

private struct SwitchFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("code-switch-\(UUID())")
    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    func write(_ path: String, _ text: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
    func read(_ path: String) throws -> String { try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }
    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Test func codeSwitchForwardAndReverseActuallyRotateLegacyFiles() throws {
    // A no-op or reversed argument order must fail the literal on-disk contents.
    let fixture = try SwitchFixture(); defer { fixture.remove() }
    try fixture.write("Sources/A.swift", "original")
    try fixture.write("Sources/A.swift.bak", "refactored")
    let entries = try CodeSwitchService.scan(root: fixture.root.path)
    #expect(entries.map(\.relativePath) == ["Sources/A.swift"])
    let report = CodeSwitchService.perform(root: fixture.root.path, entries: entries,
        selectedPaths: Set(entries.map(\.sourcePath)), direction: .forward)
    #expect(report.changedPaths.count == 1)
    #expect(report.failures.isEmpty)
    #expect(try fixture.read("Sources/A.swift") == "refactored")
    #expect(try fixture.read("Sources/A.swift.tmp") == "original")
    #expect(!fixture.exists("Sources/A.swift.bak"))
    let reverseEntries = try CodeSwitchService.scan(root: fixture.root.path)
    let reverse = CodeSwitchService.perform(root: fixture.root.path, entries: reverseEntries,
        selectedPaths: Set(reverseEntries.map(\.sourcePath)), direction: .reverse)
    #expect(reverse.changedPaths.count == 1)
    #expect(try fixture.read("Sources/A.swift") == "original")
    #expect(try fixture.read("Sources/A.swift.bak") == "refactored")
    #expect(!fixture.exists("Sources/A.swift.tmp"))
}

@Test func codeSwitchSelectedAutoSupportsNativeApplicationBackups() throws {
    let fixture = try SwitchFixture(); defer { fixture.remove() }
    try fixture.write("A.m", "current")
    try fixture.write("A.m.confution-bak", "backup")
    try fixture.write("B.mm", "second")
    try fixture.write("B.mm.bak", "untouched backup")
    var entries = try CodeSwitchService.scan(root: fixture.root.path)
    let path = fixture.root.appendingPathComponent("A.m").path
    let report = CodeSwitchService.perform(root: fixture.root.path, entries: entries,
        selectedPaths: [path], direction: .auto)
    #expect(report.changedPaths == [path])
    #expect(try fixture.read("A.m") == "backup")
    #expect(try fixture.read("A.m.confution-tmp") == "current")
    #expect(try fixture.read("B.mm") == "second")
    #expect(try fixture.read("B.mm.bak") == "untouched backup")
    entries = try CodeSwitchService.scan(root: fixture.root.path)
    let reverse = CodeSwitchService.perform(root: fixture.root.path, entries: entries,
        selectedPaths: [path], direction: .auto)
    #expect(reverse.changedPaths == [path])
    #expect(try fixture.read("A.m") == "current")
    #expect(try fixture.read("A.m.confution-bak") == "backup")
}

@Test func codeSwitchSkipsIgnoredTreesAndRefusesAmbiguousVersions() throws {
    let fixture = try SwitchFixture(); defer { fixture.remove() }
    for directory in ["Pods", ".git", "DerivedData", "App.xcodeproj", "build", "Excluded"] {
        try fixture.write("\(directory)/Ignore.swift", "current")
        try fixture.write("\(directory)/Ignore.swift.bak", "backup")
    }
    try fixture.write("A.swift", "current")
    try fixture.write("A.swift.bak", "backup")
    try fixture.write("A.swift.tmp", "temporary")
    let entries = try CodeSwitchService.scan(root: fixture.root.path, ignorePatterns: ["Excluded"])
    #expect(entries.map(\.relativePath) == ["A.swift"])
    for direction in CodeSwitchService.Direction.allCases {
        let result = CodeSwitchService.perform(root: fixture.root.path, entries: entries,
            selectedPaths: Set(entries.map(\.sourcePath)), direction: direction)
        #expect(result.changedPaths.isEmpty)
        #expect(!result.failures.isEmpty)
    }
    #expect(try fixture.read("A.swift") == "current")
    #expect(try fixture.read("A.swift.bak") == "backup")
    #expect(try fixture.read("A.swift.tmp") == "temporary")
}

@Test func codeSwitchNeverFollowsSourceOrBackupSymlinks() throws {
    let fixture = try SwitchFixture(); defer { fixture.remove() }
    let outside = try SwitchFixture(); defer { outside.remove() }
    try outside.write("External.swift", "external")
    try fixture.write("Safe.swift", "safe")
    try FileManager.default.createSymbolicLink(at: fixture.root.appendingPathComponent("Safe.swift.bak"),
        withDestinationURL: outside.root.appendingPathComponent("External.swift"))
    try FileManager.default.createSymbolicLink(at: fixture.root.appendingPathComponent("Linked.swift"),
        withDestinationURL: outside.root.appendingPathComponent("External.swift"))
    let entries = try CodeSwitchService.scan(root: fixture.root.path)
    let report = CodeSwitchService.perform(root: fixture.root.path, entries: entries,
        selectedPaths: Set(entries.map(\.sourcePath)), direction: .auto)
    #expect(report.changedPaths.isEmpty)
    #expect(try fixture.read("Safe.swift") == "safe")
    #expect(try outside.read("External.swift") == "external")
}

@Test func codeSwitchPreservesFilesChangedAfterScanning() throws {
    let fixture = try SwitchFixture(); defer { fixture.remove() }
    try fixture.write("A.swift", "current")
    try fixture.write("A.swift.bak", "backup")
    let entries = try CodeSwitchService.scan(root: fixture.root.path)
    try fixture.write("A.swift", "edited after scanning")
    let report = CodeSwitchService.perform(root: fixture.root.path, entries: entries,
        selectedPaths: Set(entries.map(\.sourcePath)), direction: .forward)
    #expect(report.changedPaths.isEmpty)
    #expect(report.failures.contains { $0.contains("扫描后版本已变化") })
    #expect(try fixture.read("A.swift") == "edited after scanning")
    #expect(try fixture.read("A.swift.bak") == "backup")
    #expect(!fixture.exists("A.swift.tmp"))
}

@Test func codeSwitchRejectsAnotherRoot() throws {
    let fixture = try SwitchFixture(); defer { fixture.remove() }
    let another = try SwitchFixture(); defer { another.remove() }
    try fixture.write("A.swift", "current")
    try fixture.write("A.swift.bak", "legacy")
    let entries = try CodeSwitchService.scan(root: fixture.root.path)
    let report = CodeSwitchService.perform(root: another.root.path, entries: entries,
        selectedPaths: Set(entries.map(\.sourcePath)), direction: .forward)
    #expect(report.changedPaths.isEmpty)
    #expect(!report.failures.isEmpty)
    #expect(try fixture.read("A.swift") == "current")
    #expect(try fixture.read("A.swift.bak") == "legacy")
}

// Choosing the legacy chain, refusing both chains, or consuming an inactive
// backup must fail the actual version contents in this regression.
@Test(arguments: [false, true], [false, true])
func codeSwitchUsesAppliedVersionChainAndPreservesLegacyHistory(reversed: Bool, legacyTemporary: Bool) throws {
    let fixture = try SwitchFixture(); defer { fixture.remove() }
    try fixture.write("A.swift", "current")
    try fixture.write("A.swift.bak", "rejected model output")
    if legacyTemporary { try fixture.write("A.swift.tmp", "older legacy source") }
    let activeSuffix = reversed ? ".confution-tmp" : ".confution-bak"
    let savedSuffix = reversed ? ".confution-bak" : ".confution-tmp"
    try fixture.write("A.swift" + activeSuffix, "active alternative")
    var entries = try CodeSwitchService.scan(root: fixture.root.path)
    let entry = try #require(entries.first)
    #expect(entry.issue == nil)
    #expect(entry.usesNativeBackup)
    let path = fixture.root.appendingPathComponent("A.swift").path
    let first = CodeSwitchService.perform(root: fixture.root.path, entries: entries, selectedPaths: [path],
        direction: reversed ? .reverse : .forward)
    #expect(first.failures.isEmpty)
    #expect(first.changedPaths == [path])
    #expect(try fixture.read("A.swift") == "active alternative")
    #expect(try fixture.read("A.swift" + savedSuffix) == "current")
    #expect(!fixture.exists("A.swift" + activeSuffix))
    entries = try CodeSwitchService.scan(root: fixture.root.path)
    let second = CodeSwitchService.perform(root: fixture.root.path, entries: entries, selectedPaths: [path], direction: .auto)
    #expect(second.failures.isEmpty)
    #expect(second.changedPaths == [path])
    #expect(try fixture.read("A.swift") == "current")
    #expect(try fixture.read("A.swift" + activeSuffix) == "active alternative")
    #expect(try fixture.read("A.swift.bak") == "rejected model output")
    if legacyTemporary { #expect(try fixture.read("A.swift.tmp") == "older legacy source") }
}

@Test func codeSwitchStillRejectsAmbiguousActiveVersionsWithLegacyHistory() throws {
    let fixture = try SwitchFixture(); defer { fixture.remove() }
    try fixture.write("A.swift", "current")
    try fixture.write("A.swift.bak", "rejected")
    try fixture.write("A.swift.confution-bak", "native backup")
    try fixture.write("A.swift.confution-tmp", "native temporary")
    let entries = try CodeSwitchService.scan(root: fixture.root.path)
    #expect(entries.first?.issue != nil)
    let report = CodeSwitchService.perform(root: fixture.root.path, entries: entries,
        selectedPaths: Set(entries.map(\.sourcePath)), direction: .auto)
    #expect(report.changedPaths.isEmpty)
    #expect(try fixture.read("A.swift") == "current")
    #expect(try fixture.read("A.swift.bak") == "rejected")
    #expect(try fixture.read("A.swift.confution-bak") == "native backup")
    #expect(try fixture.read("A.swift.confution-tmp") == "native temporary")
}

@Test func codeSwitchRequiresRefreshWhenAppliedVersionAppearsAfterLegacyScan() throws {
    let fixture = try SwitchFixture(); defer { fixture.remove() }
    try fixture.write("A.swift", "current")
    try fixture.write("A.swift.bak", "legacy")
    let entries = try CodeSwitchService.scan(root: fixture.root.path)
    try fixture.write("A.swift.confution-bak", "new active backup")
    let report = CodeSwitchService.perform(root: fixture.root.path, entries: entries,
        selectedPaths: Set(entries.map(\.sourcePath)), direction: .auto)
    #expect(report.changedPaths.isEmpty)
    #expect(!report.failures.isEmpty)
    #expect(try fixture.read("A.swift") == "current")
    #expect(try fixture.read("A.swift.bak") == "legacy")
    #expect(try fixture.read("A.swift.confution-bak") == "new active backup")
}

@Test func codeSwitchNeverScansOrRotatesRecoverySnapshots() throws {
    let fixture = try SwitchFixture(); defer { fixture.remove() }
    let relative = ".confution-backups/pod-rename-example/source-0"
    try fixture.write(relative + "/Feature.swift", "snapshot")
    try fixture.write(relative + "/Feature.swift.confution-bak", "older")
    #expect(try CodeSwitchService.scan(root: fixture.root.path).isEmpty)
    #expect(throws: (any Error).self) {
        try CodeSwitchService.scan(root: fixture.root.appendingPathComponent(relative).path)
    }
    #expect(try fixture.read(relative + "/Feature.swift") == "snapshot")
    #expect(try fixture.read(relative + "/Feature.swift.confution-bak") == "older")
}
