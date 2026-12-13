import Foundation
import Testing
@testable import ConfutionApp

@MainActor private struct RecoveryGateFixture {
    let root: URL
    let source: URL
    let injectionSource: URL
    let state: AppState
    let original = "let original = 1"
    let candidate = "let candidate = 2"
    let injectionOriginal = "- (int)work { return 1; }\n"

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("recovery-gate-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        source = root.appendingPathComponent("Feature.swift")
        let injectionRoot = root.appendingPathComponent("injection")
        try FileManager.default.createDirectory(at: injectionRoot, withIntermediateDirectories: true)
        injectionSource = injectionRoot.appendingPathComponent("Feature.m")
        try original.write(to: source, atomically: true, encoding: .utf8)
        try injectionOriginal.write(to: injectionSource, atomically: true, encoding: .utf8)
        state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage(),
            projectCompiler: ProjectCompilation(journalRoot: root.appendingPathComponent("journals")))
        state.projectPath = root.path
        state.candidateSourceRoot = root.path
        state.candidates = [source.path: candidate]
        state.buildSettings.workingDirectory = root.path
        state.injectionPath = injectionRoot.path
        state.blacklistRules = []
        state.injRatio = 100
        state.injRandomized = false
    }

    func waitUntilIdle() async throws {
        // These tests verify recovery, not elapsed time. The enclosing test's
        // time limit bounds a real hang without counting unrelated MainActor
        // layout work as a five-second process failure.
        while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    }

    func waitForBuildEdit() async throws {
        let marker = root.appendingPathComponent("build-edited")
        while !FileManager.default.fileExists(atPath: marker.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func verifyGateAndRecover() async throws {
        #expect(!state.compilationRecoveryIssues.isEmpty)
        #expect(try String(contentsOf: source, encoding: .utf8) == "external edit")
        state.runInjection()
        #expect(!state.isRunning)
        try await waitUntilIdle()
        #expect(try String(contentsOf: injectionSource, encoding: .utf8) == injectionOriginal)
        await state.recoverInterruptedCompilation()
        #expect(!state.compilationRecoveryIssues.isEmpty)
        try candidate.write(to: source, atomically: true, encoding: .utf8)
        await state.recoverInterruptedCompilation()
        #expect(state.compilationRecoveryIssues.isEmpty)
        #expect(try String(contentsOf: source, encoding: .utf8) == original)
        state.runInjection()
        try await waitUntilIdle()
        #expect(try String(contentsOf: injectionSource, encoding: .utf8) != injectionOriginal)
    }
}

@MainActor @Test(.timeLimit(.minutes(1)), arguments: [false, true], [false, true])
func recoveryConflictClosesGateAfterCandidateBuildOrApply(apply: Bool, cancel: Bool) async throws {
    let fixture = try RecoveryGateFixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    fixture.state.buildSettings.customCommand = "printf 'external edit' > Feature.swift; touch build-edited" + (cancel ? "; sleep 30" : "")
    if apply {
        fixture.state.applyReviewedCandidates(paths: [fixture.source.path], expectedCandidates: fixture.state.candidates,
            originals: [fixture.source.path: Data(fixture.original.utf8)])
    } else { fixture.state.validateCandidateBuild() }
    if cancel {
        try await fixture.waitForBuildEdit()
        fixture.state.stopRun()
    }
    try await fixture.waitUntilIdle()
    try await fixture.verifyGateAndRecover()
}

@MainActor @Test(.timeLimit(.minutes(1))) func recoveryConflictClosesGateEvenWhenPerFileValidationIsCancelled() async throws {
    let fixture = try RecoveryGateFixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    fixture.state.candidates = [:]
    fixture.state.buildSettings.customCommand = "printf 'external edit' > Feature.swift; touch build-edited; sleep 30"
    let (generationStarted, signal) = AsyncStream<Void>.makeStream()
    defer { signal.finish() }
    let task = Task { @MainActor in
        await fixture.state.runPerFileRefactor(config: APIConfig(name: "fixture"), files: [
            .init(relativePath: "Feature.swift", absolutePath: fixture.source.path, size: 0)
        ], root: fixture.root.path, returnsSource: true) { _, _, _ in
            signal.yield()
            signal.finish()
            return fixture.candidate
        }
        signal.finish()
    }
    defer { task.cancel() }
    // Start the build readiness deadline after the queued MainActor work and
    // symbol scan reach generation, rather than charging UI-test scheduling
    // delays to the child process that has not been launched yet.
    var generation = generationStarted.makeAsyncIterator()
    try #require(await generation.next() != nil)
    do { try await fixture.waitForBuildEdit() }
    catch {
        task.cancel()
        await task.value
        throw error
    }
    task.cancel()
    await task.value
    try await fixture.verifyGateAndRecover()
}

private actor RecoveryGateGenerationProbe {
    private(set) var started: Set<String> = []
    private(set) var cancelled = false

    func generate(file: SourceFileRef) async throws -> String {
        started.insert(file.relativePath)
        if file.relativePath == "Feature.swift" {
            while started.count < 2 { await Task.yield() }
        } else if file.relativePath == "Second.swift" {
            do { try await Task.sleep(for: .seconds(2)) }
            catch { cancelled = true; throw error }
        }
        return "let candidate = 2"
    }
}

@MainActor @Test(.timeLimit(.minutes(1))) func recoveryConflictCancelsOutstandingGenerationAndStopsTheQueue() async throws {
    let fixture = try RecoveryGateFixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    fixture.state.candidates = [:]
    let files = try ["Feature.swift", "Second.swift", "Third.swift"].map { name in
        let source = fixture.root.appendingPathComponent(name)
        try fixture.original.write(to: source, atomically: true, encoding: .utf8)
        return SourceFileRef(relativePath: name, absolutePath: source.path, size: 0)
    }
    fixture.state.buildSettings.customCommand = "printf 'external edit' > Feature.swift"
    var config = APIConfig(name: "fixture")
    config.concurrentLimit = 2
    let probe = RecoveryGateGenerationProbe()
    await fixture.state.runPerFileRefactor(config: config, files: files, root: fixture.root.path, returnsSource: true) { file, _, _ in
        try await probe.generate(file: file)
    }
    #expect(await probe.started == ["Feature.swift", "Second.swift"])
    #expect(await probe.cancelled)
    #expect(fixture.state.candidates.isEmpty)
    #expect(fixture.state.currentStatusText.contains("恢复"))
    try await fixture.verifyGateAndRecover()
}

@Test(arguments: [false, true])
func recoveryConflictRemainsStructuredForNativeAndDartUntilExplicitRecovery(dart: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("recovery-result-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let name = dart ? "Feature.dart" : "Feature.swift"
    let source = root.appendingPathComponent(name)
    try Data("original".utf8).write(to: source)
    let compiler = ProjectCompilation(journalRoot: root.appendingPathComponent("journals"))
    let file = SourceFileRef(relativePath: name, absolutePath: source.path, size: 0)
    let result: RefactorValidation.Result
    if dart {
        let analyzer = root.appendingPathComponent("analyzer")
        try Data("#!/bin/sh\nprintf 'external edit' > Feature.dart\n".utf8).write(to: analyzer)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: analyzer.path)
        result = await compiler.validateDart(code: "candidate", file: file, root: root.path, executable: analyzer.path)
    } else {
        var settings = BuildValidationSettings()
        settings.customCommand = "printf 'external edit' > Feature.swift"
        settings.workingDirectory = root.path
        result = await RefactorValidation.validate(code: "candidate", file: file, root: root.path,
            buildSettings: settings, compiler: compiler)
    }
    #expect(!result.accepted)
    #expect(!result.recoveryIssues.isEmpty)
    try Data("candidate".utf8).write(to: source)
    var disabled = BuildValidationSettings()
    disabled.performsBuildValidation = false
    let blocked = await compiler.validateCandidates(candidates: [source.path: "later candidate"], root: root.path, settings: disabled)
    #expect(!blocked.accepted)
    #expect(blocked.recoveryIssues == result.recoveryIssues)
    #expect(try Data(contentsOf: source) == Data("candidate".utf8))
    let report = await compiler.recoverInterruptedValidations()
    #expect(report.issues.isEmpty)
    #expect(try Data(contentsOf: source) == Data("original".utf8))
    let cleared = await compiler.validateCandidates(candidates: [source.path: "later candidate"], root: root.path, settings: disabled)
    #expect(cleared.accepted)
    #expect(cleared.recoveryIssues.isEmpty)
}
