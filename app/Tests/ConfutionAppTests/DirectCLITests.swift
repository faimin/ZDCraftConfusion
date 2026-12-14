import Foundation
import Testing
@testable import ConfutionApp

private final class CollectedOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""
    func append(_ text: String) { lock.withLock { value += text } }
    var text: String { lock.withLock { value } }
}

@Test(.timeLimit(.minutes(1)), arguments: ["codex", "claude"], [0, 6])
func directAgentReceivesLargePromptThroughClosedStdin(kind: String, startupDelay: Int) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cli-stdin-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let executable = root.appendingPathComponent("fixture")
    try """
    #!/bin/sh
    printf '%s\\n' "$@" > args.txt
    /bin/sleep \(startupDelay)
    /bin/cat > prompt.txt
    """.write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let prompt = String(repeating: "源码\n`literal` $(untouched) \"value\"\n", count: 6000)
    let runner = LineStreamProcess()
    // This checks stdin delivery and EOF, not shared-runner startup latency.
    // The test time limit cancels and joins the runner before fixture cleanup.
    let status: Int32 = await withTaskCancellationHandler {
        if kind == "codex" {
            return await DirectCLI.runCodexExec(binary: executable.path, cwd: root.path, prompt: prompt, runner: runner, onText: { _ in })
        } else {
            return await DirectCLI.runClaudeExec(binary: executable.path, cwd: root.path, prompt: prompt, runner: runner, onText: { _ in })
        }
    } onCancel: { runner.terminate() }
    try #require(status == 0)
    #expect(try String(contentsOf: root.appendingPathComponent("prompt.txt"), encoding: .utf8) == prompt)
    let args = try String(contentsOf: root.appendingPathComponent("args.txt"), encoding: .utf8)
    #expect(!args.contains("untouched"))
    if kind == "codex" {
        #expect(args.contains("--ephemeral\n"))
        #expect(args.hasSuffix("-\n"))
    }
}

@Test func aiderReceivesLargePromptThroughMessageFileAndRemovesIt() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("aider-prompt-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let executable = root.appendingPathComponent("fixture")
    try """
    #!/bin/sh
    printf '%s\\n' "$@" > args.txt
    test "$1" = --message-file || exit 31
    printf '%s' "$2" > prompt-path.txt
    /bin/cat "$2" > prompt.txt
    """.write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let prompt = String(repeating: "源码\n`literal` $(untouched)\n", count: 10000)
    let status = await DirectCLI.runAiderExec(binary: executable.path, cwd: root.path, prompt: prompt,
        files: ["Feature with space.swift"], model: "fixture model", effort: "high", onText: { _ in })
    #expect(status == 0)
    if status == 0 {
        #expect(try String(contentsOf: root.appendingPathComponent("prompt.txt"), encoding: .utf8) == prompt)
        let path = try String(contentsOf: root.appendingPathComponent("prompt-path.txt"), encoding: .utf8)
        #expect(!FileManager.default.fileExists(atPath: path))
        let args = try String(contentsOf: root.appendingPathComponent("args.txt"), encoding: .utf8)
        #expect(args.contains("--yes-always\n"))
        #expect(args.contains("--no-auto-commits\n"))
        #expect(args.contains("--model\nfixture model\n"))
        #expect(args.contains("--reasoning-effort\nhigh\n"))
        #expect(args.contains("Feature with space.swift\n"))
    }
}

@Test(arguments: ["codex", "claude"])
func directCLIReturnsDiagnosticsAndDrainsFinalOutput(kind: String) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cli-output-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let executable = root.appendingPathComponent("fixture")
    let json = kind == "codex"
        ? "{\"type\":\"item.completed\",\"item\":{\"type\":\"agent_message\",\"text\":\"last response\"}}"
        : "{\"type\":\"result\",\"result\":\"last response\"}"
    try """
    #!/bin/sh
    printf '%s\\n' "$@" > launch-arguments.txt
    printf '%s\\n' 'fixture: login required' >&2
    printf '%s' '\(json)'
    exit 7
    """.write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let output = CollectedOutput()
    let status: Int32
    if kind == "codex" {
        status = await DirectCLI.runCodexExec(binary: executable.path, cwd: root.path, prompt: "fixture", model: "fixture model", effort: "high", onText: output.append)
    } else {
        status = await DirectCLI.runClaudeExec(binary: executable.path, cwd: root.path, prompt: "fixture", model: "fixture model", effort: "high", onText: output.append)
    }
    #expect(status == 7)
    #expect(output.text.contains("login required"))
    #expect(output.text.contains("last response"))
    let arguments = try String(contentsOf: root.appendingPathComponent("launch-arguments.txt"), encoding: .utf8)
    #expect(arguments.contains("--model\nfixture model\n"))
    if kind == "codex" {
        #expect(arguments.contains("--dangerously-bypass-approvals-and-sandbox"))
        #expect(arguments.contains("approval_policy=\"never\""))
        #expect(!arguments.contains("workspace-write"))
        #expect(arguments.contains("model_reasoning_effort=\"high\""))
    } else {
        #expect(arguments.contains("--dangerously-skip-permissions"))
        #expect(arguments.contains("bypassPermissions"))
        #expect(arguments.contains("--effort\nhigh\n"))
    }
}

@Test func lineRunnerDrainsStderrLargerThanPipeCapacity() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cli-pipe-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let executable = root.appendingPathComponent("fixture")
    try """
    #!/bin/sh
    /usr/bin/head -c 131072 /dev/zero >&2
    printf 'final'
    exit 9
    """.write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let output = CollectedOutput()
    let runner = LineStreamProcess()
    let lines = try runner.run(executable: executable.path, arguments: [], workingDirectory: root.path,
        environment: ProcessRunner.augmentedEnvironment(), onStderr: output.append)
    var received = ""
    for await line in lines { received += line }
    #expect(await runner.waitForExit() == 9)
    #expect(output.text.utf8.count == 131073)
    #expect(received == "final")
}

@Test(.timeLimit(.minutes(1))) func stoppingLineRunnerKillsTermIgnoringProcessGroup() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cli-stop-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let parentMarker = root.appendingPathComponent("parent")
    let childMarker = root.appendingPathComponent("child")
    let runner = LineStreamProcess()
    try await withTestProcessRescue(markers: [childMarker, parentMarker]) {
        try await withTaskCancellationHandler {
            let stream = try runner.run(executable: "/bin/sh", arguments: ["-c", "trap '' TERM; printf '%s' $$ > '\(parentMarker.path)'; /bin/sleep 300 & printf '%s' $! > '\(childMarker.path)'; printf 'ready\\n'; wait"],
                workingDirectory: nil, environment: ProcessRunner.augmentedEnvironment())
            var ready = false
            for await line in stream where line == "ready" { ready = true; break }
            try #require(ready, "The fixture must start before cancellation is exercised")
            let parent = try await waitForTestPID(at: parentMarker)
            let child = try await waitForTestPID(at: childMarker)
            let stoppedAt = ContinuousClock.now
            runner.terminate()
            #expect(await runner.waitForExit() == -1, "Stop must cancel the worker rather than wait for its natural exit")
            try await waitForTestProcessExit(parent)
            try await waitForTestProcessExit(child)
            if ProcessTestTiming.enabled {
                #expect(stoppedAt.duration(to: .now) < .seconds(2), "Stop must finish even when the wrapper and child ignore TERM")
            }
        } onCancel: { runner.terminate() }
    }
}

@Test(.timeLimit(.minutes(1)), arguments: [0, 3])
func acpDrainsDiagnosticsWhileWaitingForProtocolResponse(startupDelay: Int) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("acp-pipe-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let executable = root.appendingPathComponent("fixture")
    try """
    #!/bin/sh
    /bin/sleep \(startupDelay)
    /usr/bin/head -c 131072 /dev/zero >&2
    printf 'fixture diagnostic\\n' >&2
    read -r request
    printf '%s\\n' '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1}}'
    read -r request
    printf '%s\\n' '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"fixture-session"}}'
    read -r request
    printf '%s\\n' '{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}'
    read -r request
    """.write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let output = CollectedOutput()
    let client = ACPClient(cwd: root.path) { _, _ in false }
    let stream = try await client.start(executable: executable.path, arguments: [])
    let consumer = Task { for await chunk in stream { output.append(chunk) } }
    let session: String
    do { session = try await client.runPrompt("fixture") }
    catch {
        await client.shutdown()
        await consumer.value
        throw error
    }
    await client.shutdown()
    await consumer.value
    #expect(session == "fixture-session", "Diagnostics must not block ACP responses")
    #expect(output.text.contains("fixture diagnostic"))
}
