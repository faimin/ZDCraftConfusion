import Foundation
import Testing
@testable import ConfutionApp

@MainActor
@Test func providerCancellationAlsoShowsStoppedWithoutFailure() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("provider-cancel-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("Feature.m")
    try "int value = 1;".write(to: url, atomically: true, encoding: .utf8)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    await state.runPerFileRefactor(config: APIConfig(name: "fixture"), files: [
        SourceFileRef(relativePath: "Feature.m", absolutePath: url.path, size: 0)
    ], root: root.path) { _, _, _ in throw CancellationError() }
    #expect(state.candidates.isEmpty)
    #expect(state.failedFiles.isEmpty)
    #expect(state.currentStatusText == "当前状态：已停止")
}

@Test func rateLimitReservationsRecheckCapacityAfterWaiting() async {
    let client = APIClient()
    var config = APIConfig(name: "limited-fixture")
    config.rateLimit = 1
    let start = Date(timeIntervalSince1970: 1000)
    #expect(await client.reserveRateLimitSlot(config: config, now: start) == 0)
    #expect(await client.reserveRateLimitSlot(config: config, now: start) == 60)
    #expect(await client.reserveRateLimitSlot(config: config, now: start) == 60)
    #expect(await client.reserveRateLimitSlot(config: config, now: start.addingTimeInterval(60)) == 0)
    #expect(await client.reserveRateLimitSlot(config: config, now: start.addingTimeInterval(60)) == 60)
    #expect(await client.reserveRateLimitSlot(config: config, now: start.addingTimeInterval(119)) == 1)
}

@MainActor
@Test func cancellationDiscardsLateGenerationResults() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cancel-refactor-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("Feature.m")
    try "int original = 1;".write(to: url, atomically: true, encoding: .utf8)
    let file = SourceFileRef(relativePath: "Feature.m", absolutePath: url.path, size: 0)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    let (events, continuation) = AsyncStream<Void>.makeStream()
    let task = Task { @MainActor in
        await state.runPerFileRefactor(config: APIConfig(name: "fixture"), files: [file], root: root.path) { _, code, _ in
            continuation.yield(())
            do { try await Task.sleep(for: .seconds(30)) } catch {}
            return code
        }
    }
    for await _ in events { break }
    task.cancel()
    await task.value
    continuation.finish()
    #expect(state.candidates.isEmpty)
    #expect(state.failedFiles.isEmpty)
    #expect(state.currentStatusText == "当前状态：已停止")
    #expect(try String(contentsOf: url, encoding: .utf8) == "int original = 1;")
}

@MainActor
@Test func consecutiveFailureLimitStopsQueueAndSuccessResetsCount() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("failure-refactor-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = try (0..<35).map { index in
        let name = "Feature\(index).m"
        let url = root.appendingPathComponent(name)
        try "int value = 1;".write(to: url, atomically: true, encoding: .utf8)
        return SourceFileRef(relativePath: name, absolutePath: url.path, size: 0)
    }
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    await state.runPerFileRefactor(config: APIConfig(name: "fixture"), files: files, root: root.path) { file, code, _ in
        if file.relativePath == "Feature14.m" { return code }
        throw APIClientError.other("fixture failure")
    }
    #expect(state.candidates.count == 1)
    #expect(state.failedFiles.count == 29)
    #expect(!state.failedFiles.contains("Feature30.m"))
    #expect(state.currentStatusText == "当前状态：连续失败，已停止")
}

private actor GenerationProbe {
    private let releaseAt: Int
    private var active = 0
    private var peak = 0
    private var started = 0
    private var released = false
    private var waiters: [AsyncStream<Void>.Continuation] = []

    init(releaseAt: Int = 2) { self.releaseAt = releaseAt }

    func generate(_ code: String) async throws -> String {
        started += 1
        active += 1
        peak = max(peak, active)
        defer { active -= 1 }
        if !released {
            if active == releaseAt { release() }
            else {
                let (events, continuation) = AsyncStream<Void>.makeStream()
                waiters.append(continuation)
                // Cancellation ends AsyncStream iteration, so a broken
                // admission limit cannot strand a checked continuation.
                for await _ in events { break }
            }
        }
        try Task.checkCancellation()
        return code
    }

    func release() {
        released = true
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.finish() }
    }

    func counts() -> (started: Int, peak: Int) { (started, peak) }
}

@MainActor
@Test(.timeLimit(.minutes(1)), arguments: [0, 31])
func fileConcurrencyClampsRestoredConfiguration(_ configured: Int) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("clamp-refactor-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = try (0..<32).map { index in
        let name = "Feature\(index).m"
        let url = root.appendingPathComponent(name)
        try "int value = 1;".write(to: url, atomically: true, encoding: .utf8)
        return SourceFileRef(relativePath: name, absolutePath: url.path, size: 0)
    }
    let expected = configured == 0 ? 1 : 30
    let probe = GenerationProbe(releaseAt: expected)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    var config = APIConfig(name: "fixture")
    config.concurrentLimit = configured
    await state.runPerFileRefactor(config: config, files: files, root: root.path) { _, code, _ in
        try await probe.generate(code)
    }
    #expect(await probe.counts().peak == expected)
    #expect(state.candidates.count == files.count)
}

private actor StartedFileCount {
    private(set) var value = 0
    func record() { value += 1 }
}

@MainActor
@Test func concurrentFailureStopCancelsOutstandingWorkWithoutQueuingMore() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("parallel-failures-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = try (0..<40).map { index in
        let name = "Feature\(index).m"
        let url = root.appendingPathComponent(name)
        try "int value = 1;".write(to: url, atomically: true, encoding: .utf8)
        return SourceFileRef(relativePath: name, absolutePath: url.path, size: 0)
    }
    let count = StartedFileCount()
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    var config = APIConfig(name: "fixture")
    config.concurrentLimit = 3
    await state.runPerFileRefactor(config: config, files: files, root: root.path) { _, _, _ in
        await count.record()
        throw APIClientError.other("fixture failure")
    }
    #expect(await count.value >= 15)
    #expect(await count.value <= 17)
    #expect(state.failedFiles.count == 15)
    #expect(state.candidates.isEmpty)
    #expect(state.currentStatusText == "当前状态：连续失败，已停止")
}

@MainActor
@Test(.timeLimit(.minutes(1))) func configuredFileConcurrencyOverlapsGenerationAndPreservesCandidates() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("parallel-refactor-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = try (0..<6).map { index in
        let name = "Feature\(index).m"
        let url = root.appendingPathComponent(name)
        try "int value\(index) = \(index);".write(to: url, atomically: true, encoding: .utf8)
        return SourceFileRef(relativePath: name, absolutePath: url.path, size: 0)
    }
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    var config = APIConfig(name: "fixture")
    config.concurrentLimit = 2
    let probe = GenerationProbe()
    // Only actual concurrent admission releases the barrier. The test time
    // limit cancels a broken serial implementation without faking overlap.
    await state.runPerFileRefactor(config: config, files: files, root: root.path, returnsSource: true) { _, code, _ in
        try await probe.generate(code)
    }
    let counts = await probe.counts()
    #expect(counts.peak == 2)
    #expect(counts.started == files.count)
    #expect(state.candidates.count == files.count)
    #expect(state.failedFiles.isEmpty)
    #expect(state.progress == 1)
    for (index, file) in files.enumerated() {
        #expect(state.candidates[file.absolutePath] == "int value\(index) = \(index);")
        #expect(try String(contentsOfFile: file.absolutePath, encoding: .utf8) == "int value\(index) = \(index);")
    }
}
