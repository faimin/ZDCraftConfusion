import Foundation
import Darwin
import Testing
@testable import ConfutionApp

private func modelFixture() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("model-tests-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

@Test func explicitModelOutsideDiscoveryIsUsed() throws {
    let directory = try modelFixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let chosen = directory.appendingPathComponent("chosen.gguf")
    let other = directory.appendingPathComponent("other.gguf")
    try Data("GGUF".utf8).write(to: chosen)
    try Data("GGUF".utf8).write(to: other)
    #expect(try LocalModels.resolveGGUFPath(selected: chosen.path, discovered: [other.path]) == chosen.path)
    #expect(throws: (any Error).self) {
        try LocalModels.resolveGGUFPath(selected: directory.appendingPathComponent("missing.gguf").path, discovered: [other.path])
    }
    #expect(try LocalModels.resolveGGUFPath(selected: "", discovered: [other.path]) == other.path)
}

@Test func failedRuntimeNeverReturnsPartialCode() async throws {
    let directory = try modelFixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let runtime = directory.appendingPathComponent("fake-llama")
    try "#!/bin/sh\nprintf 'partial code'\nprintf 'model could not load' >&2\nexit 9\n".write(to: runtime, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runtime.path)
    do {
        _ = try await LocalModels.runGGUF(llamaCLI: runtime.path, modelPath: "/fixture/model.gguf", prompt: "test", maxTokens: 32)
        Issue.record("Nonzero runtime exit must fail instead of returning partial code")
    } catch {
        #expect(error.localizedDescription.contains("9"))
        #expect(error.localizedDescription.contains("model could not load"))
    }
}

@Test func modelDiscoveryPreservesConfiguredServer() throws {
    let ollama = APIConfig(name: "remote", provider: "Ollama（本机）", apiURL: "http://localhost:11435/proxy/api/generate")
    #expect(try APIClient.modelListRequest(for: ollama).url?.absoluteString == "http://localhost:11435/proxy/api/tags")
    let studio = APIConfig(name: "studio", provider: "LM Studio（本机）", apiKey: "fixture-token", apiURL: "http://localhost:1235/custom/v1/chat/completions")
    let studioRequest = try APIClient.modelListRequest(for: studio)
    #expect(studioRequest.url?.absoluteString == "http://localhost:1235/custom/v1/models")
    #expect(studioRequest.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token")
    let claude = APIConfig(name: "claude", provider: "Anthropic Claude", apiKey: "fixture-key", apiURL: "https://example.test/v1/messages")
    let claudeRequest = try APIClient.modelListRequest(for: claude)
    #expect(claudeRequest.url?.path == "/v1/models")
    #expect(claudeRequest.value(forHTTPHeaderField: "x-api-key") == "fixture-key")
    let gemini = APIConfig(name: "gemini", provider: "Google Gemini", apiKey: "fixture-key", apiURL: "https://example.test/v1beta/models/model-name:generateContent")
    let geminiRequest = try APIClient.modelListRequest(for: gemini)
    #expect(geminiRequest.url?.path == "/v1beta/models")
    #expect(geminiRequest.value(forHTTPHeaderField: "X-goog-api-key") == "fixture-key")
}

@Test func cancelledModelRequestStopsWithoutRetry() async {
    let client = APIClient()
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await client.callWithRetry(
            config: APIConfig(name: "cancelled", apiURL: "http://127.0.0.1:1/v1/chat/completions"),
            prompt: "fixture", log: { _ in })
    }
    do {
        _ = try await task.value
        Issue.record("Cancelled request must fail")
    } catch {
        #expect(error is CancellationError)
    }
}

@Test func cancellingInferenceTerminatesRuntimePromptly() async throws {
    let directory = try modelFixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let runtime = directory.appendingPathComponent("waiting-llama")
    let marker = directory.appendingPathComponent("started")
    try "#!/bin/sh\nprintf started > '\(marker.path)'\nexec /bin/sleep 3\n".write(to: runtime, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runtime.path)
    let task = Task {
        try await LocalModels.runGGUF(llamaCLI: runtime.path, modelPath: "/fixture/model.gguf", prompt: "test", maxTokens: 32)
    }
    for _ in 0..<100 where !FileManager.default.fileExists(atPath: marker.path) {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(FileManager.default.fileExists(atPath: marker.path))
    let clock = ContinuousClock()
    let start = clock.now
    task.cancel()
    do {
        _ = try await task.value
        Issue.record("Cancelled inference must throw")
    } catch {
        #expect(error is CancellationError)
    }
    #expect(start.duration(to: clock.now) < .seconds(1.5))
}

@Test func runtimeTimeoutCannotReturnSuccessfulPartialOutput() async throws {
    let directory = try modelFixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let runtime = directory.appendingPathComponent("timeout-runtime")
    try "#!/bin/sh\ntrap 'printf partial; exit 0' TERM\nwhile :; do :; done\n".write(to: runtime, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runtime.path)
    let result = await ProcessRunner.run(executable: runtime.path, arguments: [], timeoutSeconds: 0.15)
    #expect(result.status != 0)
    #expect(result.stderr.contains("超时"))
}

@Test func processDrainsPipesWhileWritingLargeInput() async {
    let input = String(repeating: "fixture data\n", count: 30_000)
    let result = await ProcessRunner.run(executable: "/bin/cat", arguments: [], stdinData: Data(input.utf8), timeoutSeconds: 5)
    #expect(result.status == 0)
    #expect(result.stdout == input)
}

@Test func cancellationStopsWrapperAndItsChild() async throws {
    let directory = try modelFixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let runtime = directory.appendingPathComponent("wrapper")
    let marker = directory.appendingPathComponent("child-pid")
    try "#!/bin/sh\n/bin/sleep 3 &\nprintf '%s' $! > '\(marker.path)'\nwait\n".write(to: runtime, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runtime.path)
    let task = Task { await ProcessRunner.run(executable: runtime.path, arguments: []) }
    for _ in 0..<100 where !FileManager.default.fileExists(atPath: marker.path) {
        try await Task.sleep(for: .milliseconds(10))
    }
    let clock = ContinuousClock()
    let start = clock.now
    task.cancel()
    _ = await task.value
    #expect(start.duration(to: clock.now) < .seconds(1.5))
}

@Test func cancellationKillsDetachedOutputChildIgnoringTermination() async throws {
    let directory = try modelFixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let child = directory.appendingPathComponent("child")
    let wrapper = directory.appendingPathComponent("wrapper")
    let marker = directory.appendingPathComponent("pid")
    try "#!/bin/sh\ntrap '' TERM\nprintf '%s' $$ > '\(marker.path)'\nexec /bin/sleep 10\n".write(to: child, atomically: true, encoding: .utf8)
    try "#!/bin/sh\n'\(child.path)' >/dev/null 2>&1 &\nwait\n".write(to: wrapper, atomically: true, encoding: .utf8)
    for file in [child, wrapper] {
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }
    let task = Task { await ProcessRunner.run(executable: wrapper.path, arguments: []) }
    defer { task.cancel() }
    let readinessDeadline = ContinuousClock.now.advanced(by: .seconds(5))
    var readyPID: Int32?
    while ContinuousClock.now < readinessDeadline {
        if let value = try? String(contentsOf: marker, encoding: .utf8), let pid = Int32(value), pid > 0 {
            readyPID = pid
            break
        }
        try await Task.sleep(for: .milliseconds(10))
    }
    let pid = try #require(readyPID, "The child must finish publishing its PID before cancellation")
    defer { if kill(pid, 0) == 0 { kill(pid, SIGKILL) } }
    task.cancel()
    _ = await task.value
    // Allow the system to reap an orphan killed during group cleanup.
    for _ in 0..<50 where kill(pid, 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
    #expect(kill(pid, 0) == -1)
}
