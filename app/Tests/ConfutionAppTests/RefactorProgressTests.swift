import Foundation
import Testing
@testable import ConfutionApp

private actor ProgressGenerationCount {
    private(set) var value = 0
    func generate(_ code: String) -> String { value += 1; return code + "\nint generated = 2;" }
}

@MainActor
@Test func resumeProgressReusesValidatedCandidatesInsteadOfCallingGeneratorAgain() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("progress-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("Feature.m")
    try Data("int original = 1;".utf8).write(to: file)
    let reference = SourceFileRef(relativePath: "Feature.m", absolutePath: file.path, size: 0)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.performsBuildValidation = false
    state.resumeProgress = true
    let count = ProgressGenerationCount()
    let config = APIConfig(name: "fixture")
    for _ in 0..<2 {
        await state.runPerFileRefactor(config: config, files: [reference], root: root.path, returnsSource: true) { _, code, _ in
            await count.generate(code)
        }
    }
    #expect(await count.value == 1)
    #expect(state.candidates[file.path] == "int original = 1;\nint generated = 2;")
    #expect(state.progress == 1)
}

private struct ProgressFixture {
    let root: URL
    let file: URL
    let cache: URL
    var reference: SourceFileRef { .init(relativePath: "Feature.m", absolutePath: file.path, size: 0) }
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("progress-disk-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        file = root.appendingPathComponent("Feature.m")
        cache = root.appendingPathComponent("checkpoint-cache")
        try Data("int original = 1;".utf8).write(to: file)
    }
    @MainActor func state() -> AppState {
        let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage(),
                             refactorProgressStore: RefactorProgressStore(directory: cache))
        state.projectPath = root.path
        state.buildSettings.performsBuildValidation = false
        state.resumeProgress = true
        return state
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
}

@MainActor
@Test func resumeProgressSurvivesRelaunchAndDoesNotPersistProviderSecrets() async throws {
    let fixture = try ProgressFixture(); defer { fixture.remove() }
    let counter = ProgressGenerationCount()
    var config = APIConfig(name: "fixture")
    config.apiKey = "DO-NOT-PERSIST-API-KEY"
    let first = fixture.state()
    await first.runPerFileRefactor(config: config, files: [fixture.reference], root: fixture.root.path, returnsSource: true) { _, code, _ in
        await counter.generate(code)
    }
    let second = fixture.state()
    config.id = UUID()
    config.apiKey = "CHANGED-SECRET"
    await second.runPerFileRefactor(config: config, files: [fixture.reference], root: fixture.root.path, returnsSource: true) { _, code, _ in
        await counter.generate(code)
    }
    #expect(await counter.value == 1)
    #expect(second.candidates[fixture.file.path] == "int original = 1;\nint generated = 2;")
    #expect(second.progress == 1)
    let files = progressEntryFiles(in: fixture.cache)
    var entries = 0
    for entry in files where entry.pathExtension == "json" {
        let text = try String(contentsOf: entry, encoding: .utf8)
        #expect(!text.contains("DO-NOT-PERSIST-API-KEY"))
        #expect(!text.contains("CHANGED-SECRET"))
        entries += 1
    }
    #expect(entries == 1)
}

@MainActor
@Test(arguments: ["source", "model", "budget", "protection", "build"])
func resumeProgressInvalidatesChangedInputs(_ changed: String) async throws {
    let fixture = try ProgressFixture(); defer { fixture.remove() }
    let counter = ProgressGenerationCount()
    var config = APIConfig(name: "fixture")
    await fixture.state().runPerFileRefactor(config: config, files: [fixture.reference], root: fixture.root.path, returnsSource: true) { _, code, _ in
        await counter.generate(code)
    }
    let next = fixture.state()
    switch changed {
    case "source": try Data("int replacement = 3;".utf8).write(to: fixture.file)
    case "model": config.model = "another-model"
    case "budget": config.maxOutputTokens += 1
    case "protection": next.unprotectedDirs = [fixture.root.appendingPathComponent("Excluded").path]
    case "build": next.buildSettings.requireBuild = true
    default: break
    }
    await next.runPerFileRefactor(config: config, files: [fixture.reference], root: fixture.root.path, returnsSource: true) { _, code, _ in
        await counter.generate(code)
    }
    #expect(await counter.value == 2)
}

@MainActor
@Test func clearProgressDeletesPersistedCheckpointsBeforeNextRun() async throws {
    let fixture = try ProgressFixture(); defer { fixture.remove() }
    let counter = ProgressGenerationCount()
    let state = fixture.state()
    let config = APIConfig(name: "fixture")
    await state.runPerFileRefactor(config: config, files: [fixture.reference], root: fixture.root.path, returnsSource: true) { _, code, _ in
        await counter.generate(code)
    }
    state.clearProgress()
    state.resumeProgress = true
    await state.runPerFileRefactor(config: config, files: [fixture.reference], root: fixture.root.path, returnsSource: true) { _, code, _ in
        await counter.generate(code)
    }
    #expect(await counter.value == 2)
    await state.clearProgressCheckpoints(root: fixture.root.path)
    let relaunched = fixture.state()
    await relaunched.runPerFileRefactor(config: config, files: [fixture.reference], root: fixture.root.path, returnsSource: true) { _, code, _ in
        await counter.generate(code)
    }
    #expect(await counter.value == 3)
}

@MainActor
@Test func progressHashesSourceSnapshotFromBeforeGeneration() async throws {
    let fixture = try ProgressFixture(); defer { fixture.remove() }
    let state = fixture.state()
    let config = APIConfig(name: "fixture")
    await state.runPerFileRefactor(config: config, files: [fixture.reference], root: fixture.root.path, returnsSource: true) { _, code, _ in
        try Data("int externalChange = 9;".utf8).write(to: fixture.file)
        return code + "\nint candidate = 2;"
    }
    let counter = ProgressGenerationCount()
    await fixture.state().runPerFileRefactor(config: config, files: [fixture.reference], root: fixture.root.path, returnsSource: true) { _, code, _ in
        await counter.generate(code)
    }
    #expect(await counter.value == 1)
}

@MainActor
@Test func failedGenerationNeverBecomesCompletedProgress() async throws {
    let fixture = try ProgressFixture(); defer { fixture.remove() }
    let config = APIConfig(name: "fixture")
    await fixture.state().runPerFileRefactor(config: config, files: [fixture.reference], root: fixture.root.path, returnsSource: true) { _, _, _ in
        throw APIClientError.other("fixture failure")
    }
    let counter = ProgressGenerationCount()
    await fixture.state().runPerFileRefactor(config: config, files: [fixture.reference], root: fixture.root.path, returnsSource: true) { _, code, _ in
        await counter.generate(code)
    }
    #expect(await counter.value == 1)
}

private func progressEntryFiles(in root: URL) -> [URL] {
    FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
}
