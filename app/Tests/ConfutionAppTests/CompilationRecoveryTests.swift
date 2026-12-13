import Darwin
import Foundation
import Testing
@testable import ConfutionApp

private func recoveryFixture() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("compilation-recovery-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root.resolvingSymlinksInPath()
}

@Test func compilationJournalOverrideRequiresAnAbsoluteNonemptyPath() {
    #expect(CompilationJournalStore.defaultRoot(environment: ["CONFUTION_COMPILATION_JOURNAL_ROOT": "/private/tmp/compilation-fixture"]).path == "/private/tmp/compilation-fixture")
    let normal = CompilationJournalStore.defaultRoot(environment: [:])
    for invalid in ["", "relative/journals", "~/journals", "   "] {
        #expect(CompilationJournalStore.defaultRoot(environment: ["CONFUTION_COMPILATION_JOURNAL_ROOT": invalid]) == normal)
    }
}

@Test func compilationJournalRestoresAfterOwnerDisappears() throws {
    let root = try recoveryFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("File.swift")
    try Data([0, 255, 1, 10]).write(to: source)
    let store = CompilationJournalStore(root: root.appendingPathComponent("journals"))
    var transaction: CompilationTransaction? = try store.prepare(snapshots: [.init(source: source, original: Data([0, 255, 1, 10]), candidate: Data("candidate".utf8))])
    weak let owner = transaction
    try transaction?.stage()
    #expect(try String(contentsOf: source, encoding: .utf8) == "candidate")
    // Verify the actual owner has deallocated before recovery asks for its lock.
    transaction = nil
    #expect(owner == nil)
    let recovered = store.recover()
    #expect(recovered.issues.isEmpty, "\(recovered.issues)")
    #expect(recovered.restoredFiles == [source.path])
    #expect(try Data(contentsOf: source) == Data([0, 255, 1, 10]))
    #expect(store.recover().restoredFiles.isEmpty)
}

@Test func compilationJournalOwnerReleaseUnlocksDescriptorsInheritedByAChild() throws {
    let root = try recoveryFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("File.swift")
    try Data("original".utf8).write(to: source)
    let journals = root.appendingPathComponent("journals")
    let store = CompilationJournalStore(root: journals)
    var transaction: CompilationTransaction? = try store.prepare(snapshots: [
        .init(source: source, original: Data("original".utf8), candidate: Data("candidate".utf8))
    ])
    try transaction?.stage()
    weak let owner = transaction
    var lockInfo = stat()
    try #require(stat(journals.appendingPathComponent(".lock").path, &lockInfo) == 0)
    let descriptors = try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").compactMap(Int32.init)
    let descriptor = try #require(descriptors.first { descriptor in
        var info = stat()
        return fstat(descriptor, &info) == 0 && info.st_dev == lockInfo.st_dev && info.st_ino == lockInfo.st_ino
    })
    // dup and fork retain the same open-file-description. Keep that reference
    // alive deterministically instead of racing another test's Process spawn.
    let inheritedDescriptor = dup(descriptor)
    try #require(inheritedDescriptor >= 0)
    defer { close(inheritedDescriptor) }
    #expect(store.recover().hasUnresolvedIssues)
    transaction = nil
    #expect(owner == nil)
    let recovered = store.recover()
    #expect(recovered.issues.isEmpty, "\(recovered.issues)")
    #expect(try Data(contentsOf: source) == Data("original".utf8))
}

@Test func compilationRecoveryCleansPreparedJournalBeforeAnySourceWasStaged() throws {
    let root = try recoveryFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("File.swift")
    try Data("original".utf8).write(to: source)
    let journals = root.appendingPathComponent("journals")
    let store = CompilationJournalStore(root: journals)
    do {
        let transaction = try store.prepare(snapshots: [.init(source: source, original: Data("original".utf8), candidate: Data("candidate".utf8))])
        let directory = try #require(FileManager.default.contentsOfDirectory(at: journals, includingPropertiesForKeys: nil).first { $0.pathExtension == "pending" })
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("journal.json"))) as? [String: Any])
        let entries = try #require(json["entries"] as? [[String: Any]])
        #expect(entries.first?["original"] as? String == "b3JpZ2luYWw=")
        #expect(entries.first?["path"] as? String == source.path)
        #expect(try String(contentsOf: source, encoding: .utf8) == "original")
        withExtendedLifetime(transaction) {}
    }
    let report = store.recover()
    #expect(!report.hasUnresolvedIssues)
    #expect(report.restoredFiles.isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(at: journals, includingPropertiesForKeys: nil).allSatisfy { $0.lastPathComponent == ".lock" })
    #expect(try String(contentsOf: source, encoding: .utf8) == "original")
}

@Test func compilationRecoveryPreservesExternalEditsAndRetainsOriginalBackup() throws {
    let root = try recoveryFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("File.swift")
    try Data("original".utf8).write(to: source)
    let store = CompilationJournalStore(root: root.appendingPathComponent("journals"))
    do {
        let transaction = try store.prepare(snapshots: [.init(source: source, original: Data("original".utf8), candidate: Data("candidate".utf8))])
        try transaction.stage()
        try Data("external edit".utf8).write(to: source)
        #expect(transaction.restore().hasUnresolvedIssues)
    }
    let conflicted = store.recover()
    #expect(conflicted.hasUnresolvedIssues)
    #expect(try String(contentsOf: source, encoding: .utf8) == "external edit")
    // Resolving the external edit to a known candidate permits later recovery.
    try Data("candidate".utf8).write(to: source)
    #expect(!store.recover().hasUnresolvedIssues)
    #expect(try String(contentsOf: source, encoding: .utf8) == "original")
}

@Test func compilationRecoveryReportsMissingAndCorruptJournals() throws {
    let root = try recoveryFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("File.swift")
    try Data("original".utf8).write(to: source)
    let journals = root.appendingPathComponent("journals")
    let store = CompilationJournalStore(root: journals)
    do {
        let transaction = try store.prepare(snapshots: [.init(source: source, original: Data("original".utf8), candidate: Data("candidate".utf8))])
        try transaction.stage()
    }
    let directory = try #require(FileManager.default.contentsOfDirectory(at: journals, includingPropertiesForKeys: nil).first { $0.pathExtension == "pending" })
    let manifest = directory.appendingPathComponent("journal.json")
    let bytes = try Data(contentsOf: manifest)
    try Data("invalid".utf8).write(to: manifest)
    #expect(store.recover().hasUnresolvedIssues)
    try FileManager.default.removeItem(at: directory)
    #expect(store.recover().hasUnresolvedIssues)
    #expect(try String(contentsOf: source, encoding: .utf8) == "candidate")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try bytes.write(to: manifest)
    #expect(!store.recover().hasUnresolvedIssues)
    #expect(try String(contentsOf: source, encoding: .utf8) == "original")
}

@Test func compilationRollbackFailureRetainsJournalUntilSourceIsAvailable() throws {
    let root = try recoveryFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("File.swift")
    try Data("original".utf8).write(to: source)
    let store = CompilationJournalStore(root: root.appendingPathComponent("journals"))
    do {
        let transaction = try store.prepare(snapshots: [.init(source: source, original: Data("original".utf8), candidate: Data("candidate".utf8))])
        try transaction.stage()
        try FileManager.default.removeItem(at: source)
        #expect(transaction.restore().hasUnresolvedIssues)
    }
    #expect(store.recover().hasUnresolvedIssues)
    try Data("candidate".utf8).write(to: source)
    #expect(!store.recover().hasUnresolvedIssues)
    #expect(try String(contentsOf: source, encoding: .utf8) == "original")
}

@Test func compilationRecoveryDoesNotTouchAnActiveTransaction() throws {
    let root = try recoveryFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("File.swift")
    try Data("original".utf8).write(to: source)
    let store = CompilationJournalStore(root: root.appendingPathComponent("journals"))
    let transaction = try store.prepare(snapshots: [.init(source: source, original: Data("original".utf8), candidate: Data("candidate".utf8))])
    try transaction.stage()
    #expect(store.recover().hasUnresolvedIssues)
    #expect(try String(contentsOf: source, encoding: .utf8) == "candidate")
    #expect(!transaction.restore().hasUnresolvedIssues)
    withExtendedLifetime(transaction) {}
}

@Test func compilationStagingRejectsAParentRedirectedAfterJournaling() throws {
    let root = try recoveryFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let selected = root.appendingPathComponent("selected")
    let outside = root.appendingPathComponent("outside")
    for directory in [selected, outside] { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
    let source = selected.appendingPathComponent("File.swift")
    let redirected = outside.appendingPathComponent("File.swift")
    for file in [source, redirected] { try Data("original".utf8).write(to: file) }
    let store = CompilationJournalStore(root: root.appendingPathComponent("journals"))
    let transaction = try store.prepare(snapshots: [.init(source: source, original: Data("original".utf8), candidate: Data("candidate".utf8))])
    try FileManager.default.moveItem(at: selected, to: root.appendingPathComponent("moved"))
    try FileManager.default.createSymbolicLink(at: selected, withDestinationURL: outside)
    #expect(throws: (any Error).self) { try transaction.stage() }
    #expect(try String(contentsOf: redirected, encoding: .utf8) == "original")
    #expect(transaction.restore().hasUnresolvedIssues)
}

@Test func compilationJournalIntegrityFailureDoesNotRestoreDamagedOriginalBytes() throws {
    let root = try recoveryFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("File.swift")
    try Data("original".utf8).write(to: source)
    let journals = root.appendingPathComponent("journals")
    let store = CompilationJournalStore(root: journals)
    do {
        let transaction = try store.prepare(snapshots: [.init(source: source, original: Data("original".utf8), candidate: Data("candidate".utf8))])
        try transaction.stage()
    }
    let directory = try #require(FileManager.default.contentsOfDirectory(at: journals, includingPropertiesForKeys: nil).first { $0.pathExtension == "pending" })
    let manifest = directory.appendingPathComponent("journal.json")
    var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
    var entries = try #require(json["entries"] as? [[String: Any]])
    entries[0]["original"] = Data("damaged original".utf8).base64EncodedString()
    json["entries"] = entries
    try JSONSerialization.data(withJSONObject: json).write(to: manifest)
    #expect(store.recover().hasUnresolvedIssues)
    #expect(try String(contentsOf: source, encoding: .utf8) == "candidate")
}

@Test func compilationCrashRecoveryRestoresNativeAndDartAfterSIGKILL() throws {
    let root = try recoveryFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let appRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let sources = appRoot.appendingPathComponent("Sources/ConfutionApp")
    let probe = root.appendingPathComponent("Probe.swift")
    try compilationCrashProbe.write(to: probe, atomically: true, encoding: .utf8)
    let binary = root.appendingPathComponent("probe")
    let compiler = Process()
    compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    compiler.arguments = ["swiftc", "-swift-version", "6", "-parse-as-library", "-o", binary.path, probe.path] +
        ["ProjectCompilation.swift", "CompilationJournalStore.swift", "BuildValidationSettings.swift", "ManagedSubprocess.swift"].map { sources.appendingPathComponent($0).path }
    let diagnostics = root.appendingPathComponent("compiler.log")
    _ = FileManager.default.createFile(atPath: diagnostics.path, contents: nil)
    let diagnosticHandle = try FileHandle(forWritingTo: diagnostics)
    compiler.standardOutput = diagnosticHandle
    compiler.standardError = diagnosticHandle
    try compiler.run()
    compiler.waitUntilExit()
    try diagnosticHandle.close()
    let compilerOutput = try String(contentsOf: diagnostics, encoding: .utf8)
    try #require(compiler.terminationStatus == 0, "\(compilerOutput)")

    for mode in ["native", "dart"] {
        let fixture = root.appendingPathComponent(mode)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        let source = fixture.appendingPathComponent(mode == "dart" ? "File.dart" : "File.swift")
        let other = fixture.appendingPathComponent("Other.swift")
        try Data("original".utf8).write(to: source)
        try Data("other original".utf8).write(to: other)
        let child = Process()
        child.executableURL = binary
        child.arguments = [fixture.path, mode]
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        defer {
            if child.isRunning { kill(child.processIdentifier, SIGKILL); child.waitUntilExit() }
            if let pid = try? String(contentsOf: fixture.appendingPathComponent("builder-pid"), encoding: .utf8), let number = Int32(pid) {
                kill(-number, SIGKILL)
            }
        }
        let ready = fixture.appendingPathComponent("ready")
        let deadline = Date().addingTimeInterval(10)
        while child.isRunning && !FileManager.default.fileExists(atPath: ready.path) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        try #require(FileManager.default.fileExists(atPath: ready.path), "\(mode) child must reach the awaited build")
        #expect(try String(contentsOf: source, encoding: .utf8) == "candidate")
        let store = CompilationJournalStore(root: fixture.appendingPathComponent("journals"))
        #expect(store.recover().hasUnresolvedIssues)
        kill(child.processIdentifier, SIGKILL)
        child.waitUntilExit()
        #expect(child.terminationReason == .uncaughtSignal)
        #expect(child.terminationStatus == SIGKILL)
        let recovered = store.recover()
        #expect(recovered.issues.isEmpty, "\(recovered.issues)")
        #expect(recovered.restoredFiles.count == (mode == "dart" ? 1 : 2))
        #expect(try String(contentsOf: source, encoding: .utf8) == "original")
        #expect(try String(contentsOf: other, encoding: .utf8) == "other original")
        #expect(store.recover().restoredFiles.isEmpty)
    }
}

/// Only the unrelated app/model types are stubbed; the source swap, journal,
/// process groups and awaited build execute the production implementations.
private let compilationCrashProbe = #"""
import Foundation
struct SourceFileRef: Sendable {
    let relativePath: String
    let absolutePath: String
    let size: Int
}
enum APIClientError: Error, LocalizedError {
    case other(String)
    var errorDescription: String? { if case .other(let text) = self { return text }; return nil }
}
enum RefactorValidation {
    struct Result: Sendable {
        let accepted: Bool
        let detail: String
        let buildVerified: Bool
        let recoveryIssues: [String]
        init(accepted: Bool, detail: String, buildVerified: Bool = false, recoveryIssues: [String] = []) {
            self.accepted = accepted; self.detail = detail; self.buildVerified = buildVerified
            self.recoveryIssues = recoveryIssues
        }
    }
}
enum ProcessRunner {
    static func which(_ name: String) -> String? { nil }
    static func augmentedEnvironment() -> [String: String] { ProcessInfo.processInfo.environment }
    static func run(executable: String, arguments: [String], workingDirectory: String?, environment: [String: String]?, timeoutSeconds: Double) async -> (status: Int32, stdout: String, stderr: String) {
        await ManagedSubprocess.run(executable: executable, arguments: arguments, workingDirectory: workingDirectory, environment: environment, stdinData: nil, timeoutSeconds: timeoutSeconds)
    }
}
@main struct Probe {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let compilation = ProjectCompilation(journalRoot: root.appendingPathComponent("journals"))
        let command = "printf '%s' $$ > builder-pid; /usr/bin/touch ready; exec /bin/sleep 60"
        if CommandLine.arguments[2] == "dart" {
            let analyzer = root.appendingPathComponent("dart-fixture")
            try ("#!/bin/sh\n" + command).write(to: analyzer, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: analyzer.path)
            let source = root.appendingPathComponent("File.dart")
            _ = await compilation.validateDart(code: "candidate", file: .init(relativePath: "File.dart", absolutePath: source.path, size: 0), root: root.path, executable: analyzer.path)
        } else {
            var settings = BuildValidationSettings()
            settings.workingDirectory = root.path
            settings.customCommand = command
            _ = await compilation.validateCandidates(candidates: [root.appendingPathComponent("File.swift").path: "candidate", root.appendingPathComponent("Other.swift").path: "other candidate"], root: root.path, settings: settings)
        }
    }
}
"""#
