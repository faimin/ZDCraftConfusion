import Foundation
import Testing
@testable import ConfutionApp

private final class TextBox: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    func append(_ s: String) {
        lock.lock(); text += s; lock.unlock()
    }
    var value: String {
        lock.lock(); defer { lock.unlock() }
        return text
    }
}

private var smokeEnabled: Bool {
    ProcessInfo.processInfo.environment["CONFUTION_AGENT_SMOKE"] == "1"
}

/// Manual smoke tests (not run by default): prove the app can drive the
/// already-installed agents directly, the way Craft Anything / t3code do.
/// Run with: CONFUTION_AGENT_SMOKE=1 swift test --filter Smoke
@Test(.timeLimit(.minutes(4)))
func codexExecSmoke() async {
    guard smokeEnabled else { return }
    guard let codex = ProcessRunner.which("codex") else { return }
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("confution-codex-smoke-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let box = TextBox()
    let code = await DirectCLI.runCodexExec(
        binary: codex, cwd: dir.path,
        prompt: "只回复两个字：收到，不要做任何其他事。") { box.append($0) }
    #expect(code == 0)
    #expect(box.value.contains("收到"))
}

@Test(.timeLimit(.minutes(4)))
func opencodeACPSmoke() async throws {
    guard smokeEnabled else { return }
    guard let opencode = ProcessRunner.which("opencode") else { return }
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("confution-acp-smoke-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let box = TextBox()
    let client = ACPClient(cwd: dir.path) { _, _ in false }
    let stream = try await client.start(executable: opencode, arguments: ["acp"])
    let consumer = Task {
        for await chunk in stream { box.append(chunk) }
    }
    try await client.runPrompt("只回复两个字：收到，不要做任何其他事。")
    await client.shutdown()
    consumer.cancel()
    #expect(box.value.contains("收到"))
}
