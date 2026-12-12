import Foundation
import Testing
@testable import ConfutionApp

private actor PermissionGate {
    private var pending: CheckedContinuation<Bool, Never>?
    let entered: AsyncStream<Void>.Continuation
    init(entered: AsyncStream<Void>.Continuation) { self.entered = entered }
    func ask() async -> Bool {
        await withCheckedContinuation { continuation in
            pending = continuation
            entered.yield(())
        }
    }
    func allow() { pending?.resume(returning: true); pending = nil }
}

@Test func lateACPApprovalCannotWriteAfterShutdown() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("late-permission-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("Feature.swift")
    let (events, entered) = AsyncStream<Void>.makeStream()
    let permission = PermissionGate(entered: entered)
    let fixture = try ACPFixture()
    defer { fixture.remove() }
    let client = ACPClient(cwd: root.path) { _, _ in await permission.ask() }
    _ = try await client.start(executable: fixture.python, arguments: [fixture.script.path])
    _ = try await client.prepareSession()
    let request: JSONValue = .object([
        "jsonrpc": .string("2.0"), "id": .int(7), "method": .string("fs/write_text_file"),
        "params": .object(["sessionId": .string("fixture"), "path": .string(url.path), "content": .string("late write")])
    ])
    let handler = Task { await client.handleLine(String(decoding: request.serialized(), as: UTF8.self)) }
    for await _ in events { break }
    await client.shutdown()
    await permission.allow()
    await handler.value
    #expect(!FileManager.default.fileExists(atPath: url.path))
}

@Test func terminatedLineRunnerCannotLaunchLater() async {
    let runner = LineStreamProcess()
    runner.terminate()
    do {
        _ = try runner.run(executable: "/usr/bin/true", arguments: [], workingDirectory: nil, environment: [:])
        _ = await runner.waitForExit()
        Issue.record("A stopped runner launched another process")
    } catch is CancellationError {} catch { Issue.record("Unexpected error: \(error)") }
}

@Test func closedACPClientRejectsRestartAndLaterRequests() async {
    let client = ACPClient(cwd: FileManager.default.temporaryDirectory.path) { _, _ in false }
    await client.shutdown()
    do {
        _ = try await client.start(executable: "/usr/bin/true", arguments: [])
        Issue.record("A closed ACP client restarted")
    } catch {}
    let (events, continuation) = AsyncStream<Bool>.makeStream()
    let request = Task {
        do { _ = try await client.runPrompt("fixture"); continuation.yield(false) }
        catch { continuation.yield(true) }
    }
    let deadline = Task {
        do { try await Task.sleep(for: .seconds(1)); continuation.yield(false) } catch {}
    }
    var rejected = false
    for await result in events { rejected = result; break }
    deadline.cancel()
    request.cancel()
    continuation.finish()
    #expect(rejected, "A post-shutdown request must finish without waiting for the process")
    if rejected { await request.value }
}

@MainActor
@Test func applyAndRetryCannotMutateAnActiveRunsSourcesOrCounts() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("active-run-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("Feature.swift")
    try "let value = 1".write(to: url, atomically: true, encoding: .utf8)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.projectPath = root.path
    state.candidates = [url.path: "let value = 2"]
    state.failedFiles = ["Other.swift"]
    state.isRunning = true
    state.applyCandidates()
    state.retryFailedFiles()
    #expect(state.candidates[url.path] == "let value = 2")
    #expect(state.failedFiles == ["Other.swift"])
    #expect(try String(contentsOf: url, encoding: .utf8) == "let value = 1")
}

@MainActor
@Test func stopDismissesPendingPermissionAndDeniesLateSession() async {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.permissionPolicy = "询问我（推荐）"
    let permission = Task { @MainActor in await state.requestPermission(title: "fixture", detail: "") }
    while state.pendingPermissionTitle == nil { await Task.yield() }
    state.stopRun()
    let dismissed = state.pendingPermissionTitle == nil
    state.answerPermission(true) // old prompt must no longer grant permission
    #expect(dismissed)
    #expect(await permission.value == false)
}
