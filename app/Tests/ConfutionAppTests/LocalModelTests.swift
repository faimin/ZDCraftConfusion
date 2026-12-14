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

@Test(.timeLimit(.minutes(1))) func cancellingInferenceTerminatesRuntimePromptly() async throws {
    let directory = try modelFixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let runtime = directory.appendingPathComponent("waiting-llama")
    let marker = directory.appendingPathComponent("started")
    try "#!/bin/sh\nprintf '%s' $$ > '\(marker.path)'\nexec /bin/sleep 300\n".write(to: runtime, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runtime.path)
    let task = Task {
        try await LocalModels.runGGUF(llamaCLI: runtime.path, modelPath: "/fixture/model.gguf", prompt: "test", maxTokens: 32)
    }
    try await withTestProcessRescue(markers: [marker]) {
        try await withOwnedTestTask(task) {
            let pid = try await waitForTestPID(at: marker)
            let start = ContinuousClock.now
            task.cancel()
            do {
                _ = try await task.value
                Issue.record("Cancelled inference must throw")
            } catch {
                #expect(error is CancellationError)
            }
            try await waitForTestProcessExit(pid)
            if ProcessTestTiming.enabled { #expect(start.duration(to: .now) < .seconds(1.5)) }
        }
    }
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

@Test(.timeLimit(.minutes(1)), arguments: [0, 6])
func processDrainsPipesWhileWritingLargeInput(startupDelay: Int) async {
    let input = String(repeating: "fixture data\n", count: 30_000)
    let result = await ProcessRunner.run(executable: "/bin/sh", arguments: ["-c", "/bin/sleep \(startupDelay); exec /bin/cat"],
        stdinData: Data(input.utf8), timeoutSeconds: 0)
    #expect(result.status == 0)
    #expect(result.stdout == input)
}

@Test(.timeLimit(.minutes(1))) func cancellationStopsWrapperAndItsChild() async throws {
    let directory = try modelFixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let runtime = directory.appendingPathComponent("wrapper")
    let marker = directory.appendingPathComponent("child-pid")
    let parentMarker = directory.appendingPathComponent("parent-pid")
    try "#!/bin/sh\nprintf '%s' $$ > '\(parentMarker.path)'\n/bin/sleep 300 &\nprintf '%s' $! > '\(marker.path)'\nwait\n".write(to: runtime, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runtime.path)
    let task = Task { await ProcessRunner.run(executable: runtime.path, arguments: []) }
    try await withTestProcessRescue(markers: [marker, parentMarker]) {
        try await withOwnedTestTask(task) {
            let parent = try await waitForTestPID(at: parentMarker)
            let child = try await waitForTestPID(at: marker)
            let start = ContinuousClock.now
            task.cancel()
            let result = await task.value
            #expect(result.status == -1)
            #expect(result.stderr.contains("Cancelled"))
            try await waitForTestProcessExit(parent)
            try await waitForTestProcessExit(child)
            if ProcessTestTiming.enabled { #expect(start.duration(to: .now) < .seconds(1.5)) }
        }
    }
}

@Test(.timeLimit(.minutes(1)), arguments: [0, 6])
func cancellationKillsDetachedOutputChildIgnoringTermination(startupDelay: Int) async throws {
    let directory = try modelFixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let child = directory.appendingPathComponent("child")
    let wrapper = directory.appendingPathComponent("wrapper")
    let marker = directory.appendingPathComponent("pid")
    let parentMarker = directory.appendingPathComponent("parent-pid")
    try "#!/bin/sh\ntrap '' TERM\n/bin/sleep \(startupDelay)\nprintf '%s' $$ > '\(marker.path)'\nexec /bin/sleep 300\n".write(to: child, atomically: true, encoding: .utf8)
    try "#!/bin/sh\nprintf '%s' $$ > '\(parentMarker.path)'\n'\(child.path)' >/dev/null 2>&1 &\nwait\n".write(to: wrapper, atomically: true, encoding: .utf8)
    for file in [child, wrapper] {
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }
    let task = Task { await ProcessRunner.run(executable: wrapper.path, arguments: []) }
    try await withTestProcessRescue(markers: [marker, parentMarker]) {
        try await withOwnedTestTask(task) {
            let pid = try await waitForTestPID(at: marker)
            task.cancel()
            let result = await task.value
            #expect(result.status == -1)
            try await waitForTestProcessExit(pid)
            #expect(kill(pid, 0) == -1 && errno == ESRCH)
        }
    }
}
