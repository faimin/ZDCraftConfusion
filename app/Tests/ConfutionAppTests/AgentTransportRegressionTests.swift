import Darwin
import Foundation
import Synchronization
import Testing
@testable import ConfutionApp

private final class ReviewHTTPProtocol: URLProtocol, @unchecked Sendable {
    struct Fixture: Sendable {
        let response: String
        var requests: [JSONValue] = []
    }
    static let fixtures = Mutex<[String: Fixture]>([:])
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "confution-transport.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = stream.read(&bytes, maxLength: bytes.count)
                if count <= 0 { break }
                data.append(contentsOf: bytes.prefix(count))
            }
        }
        let response = Self.fixtures.withLock { fixtures in
            let key = request.url!.path
            if let json = JSONValue(data: data) { fixtures[key]?.requests.append(json) }
            return fixtures[key]?.response ?? "{}"
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                                             headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(response.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func httpFixture(provider: String, response: String, budget: Int) async throws -> (String, [JSONValue]) {
    _ = URLProtocol.registerClass(ReviewHTTPProtocol.self)
    let path = "/\(UUID())"
    ReviewHTTPProtocol.fixtures.withLock { $0[path] = .init(response: response) }
    defer { _ = ReviewHTTPProtocol.fixtures.withLock { $0.removeValue(forKey: path) } }
    let config = APIConfig(name: path, provider: provider, apiURL: "https://confution-transport.invalid\(path)", maxOutputTokens: budget, rateLimit: 100)
    let output = try await APIClient().callWithRetry(config: config, prompt: "fixture") { _ in }
    return (output, ReviewHTTPProtocol.fixtures.withLock { $0[path]?.requests ?? [] })
}

@Test(arguments: ["OpenAI", "Anthropic Claude", "Google Gemini", "Ollama（本机）"])
func httpHonorsConfiguredOutputBudget(provider: String) async throws {
    let response: String
    switch provider {
    case "Anthropic Claude": response = #"{"stop_reason":"end_turn","content":[{"type":"text","text":"complete"}]}"#
    case "Google Gemini": response = #"{"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"complete"}]}}]}"#
    case "Ollama（本机）": response = #"{"response":"complete","done":true,"done_reason":"stop"}"#
    default: response = #"{"choices":[{"finish_reason":"stop","message":{"content":"complete"}}]}"#
    }
    for budget in [64, 1_000_000] {
        let (text, requests) = try await httpFixture(provider: provider, response: response, budget: budget)
        #expect(text == "complete")
        let body = try #require(requests.first)
        let sent = provider == "Google Gemini" ? body["generationConfig"]["maxOutputTokens"] :
            provider == "Ollama（本机）" ? body["options"]["num_predict"] : body["max_tokens"]
        #expect(sent == .int(budget == 64 ? 64 : 8192))
    }
}

@Test(arguments: [
    ("OpenAI", #"{"choices":[{"finish_reason":"length","message":{"content":"partial"}}]}"#),
    ("OpenAI", #"{"choices":[{"finish_reason":"tool_calls","message":{"content":"partial"}}]}"#),
    ("OpenAI", #"{"choices":[{"message":{"content":"partial"}}]}"#),
    ("Anthropic Claude", #"{"stop_reason":"max_tokens","content":[{"type":"text","text":"partial"}]}"#),
    ("Anthropic Claude", #"{"stop_reason":"tool_use","content":[{"type":"text","text":"partial"}]}"#),
    ("Google Gemini", #"{"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"text":"partial"}]}}]}"#),
    ("Google Gemini", #"{"candidates":[{"content":{"parts":[{"text":"partial"}]}}]}"#),
    ("Ollama（本机）", #"{"response":"partial","done":false,"done_reason":"stop"}"#),
    ("Ollama（本机）", #"{"response":"partial","done":true,"done_reason":"length"}"#),
    ("Ollama（本机）", #"{"response":"partial","done":true}"#)
])
func httpRejectsUnfinishedResponses(fixture: (String, String)) async {
    await #expect(throws: (any Error).self) {
        _ = try await httpFixture(provider: fixture.0, response: fixture.1, budget: 64)
    }
}

private struct ShutdownFixture {
    let root: URL
    let python: String
    init(blockInput: Bool) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("acp-stop-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        python = ProcessRunner.which("python3") ?? "/usr/bin/python3"
        let program = #"""
        import json, os, signal, subprocess, sys, time
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        child = subprocess.Popen([sys.executable, '-c', 'import signal,time; signal.signal(signal.SIGTERM,signal.SIG_IGN); time.sleep(60)'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        with open('pids', 'w') as f: f.write(str(os.getpid()) + '\n' + str(child.pid))
        if '--block' in sys.argv:
            for line in sys.stdin:
                req = json.loads(line)
                result = {'sessionId':'fixture'} if req['method'] == 'session/new' else {}
                print(json.dumps({'jsonrpc':'2.0', 'id':req['id'], 'result':result}), flush=True)
                if req['method'] == 'session/new': break
        time.sleep(60)
        """#
        try program.write(to: root.appendingPathComponent("fixture.py"), atomically: true, encoding: .utf8)
    }
    func pids() async throws -> [Int32] {
        let url = root.appendingPathComponent("pids")
        while true {
            try Task.checkCancellation()
            if let value = try? String(contentsOf: url, encoding: .utf8), value.split(separator: "\n").count == 2 {
                return value.split(separator: "\n").compactMap { Int32($0) }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func acpShutdownAwaitsDeathEvenWhenInputIsBlocked(blockInput: Bool) async throws {
    let fixture = try ShutdownFixture(blockInput: blockInput)
    defer { fixture.remove() }
    let client = ACPClient(cwd: fixture.root.path) { _, _ in false }
    try await withACPTestClient(client) {
        _ = try await client.start(executable: fixture.python,
                                   arguments: [fixture.root.appendingPathComponent("fixture.py").path] + (blockInput ? ["--block"] : []))
        let pids = try await fixture.pids()
        defer { for pid in pids { kill(pid, SIGKILL) } }
        var prompt: Task<Void, Never>?
        if blockInput {
            _ = try await client.prepareSession()
            prompt = Task { _ = try? await client.runPrompt(String(repeating: "X", count: 4_000_000)) }
            try await Task.sleep(for: .milliseconds(150))
        }
        // An external watchdog makes regressions fail instead of hanging the suite.
        let rescued = Mutex(false)
        let rescue = Task.detached {
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard !Task.isCancelled else { return }
            rescued.withLock { $0 = true }
            for pid in pids { kill(pid, SIGKILL) }
        }
        defer { rescue.cancel() }
        let started = ContinuousClock.now
        await client.shutdown()
        let elapsed = started.duration(to: .now)
        if ProcessTestTiming.enabled { #expect(elapsed < .seconds(1.5)) }
        #expect(kill(pids[0], 0) == -1 && errno == ESRCH, "shutdown must await OS process exit")
        try await waitForTestProcessExit(pids[1])
        #expect(kill(pids[1], 0) == -1 && errno == ESRCH, "owned child must stop too")
        rescue.cancel()
        await rescue.value
        #expect(!rescued.withLock { $0 }, "Shutdown must finish without the external rescue killing its processes")
        await prompt?.value
    }
}

@Test func concurrentACPClientsKeepInputAndExitWorkersAvailable() async throws {
    let fixture = try ACPFixture()
    defer { fixture.remove() }
    let clients = (0..<40).map { _ in ACPClient(cwd: fixture.root.path) { _, _ in false } }
    let watchdog = Task {
        try? await Task.sleep(for: .seconds(5))
        if !Task.isCancelled {
            await withTaskGroup(of: Void.self) { group in
                for client in clients { group.addTask { await client.shutdown() } }
            }
        }
    }
    let completed = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
        for client in clients {
            group.addTask {
                do {
                    _ = try await client.start(executable: fixture.python, arguments: [fixture.script.path])
                    _ = try await client.prepareSession()
                    return true
                } catch { return false }
            }
        }
        var completed = 0
        for await success in group where success { completed += 1 }
        return completed
    }
    watchdog.cancel()
    await withTaskGroup(of: Void.self) { group in
        for client in clients { group.addTask { await client.shutdown() } }
    }
    #expect(completed == 40, "Blocked pipe readers must not starve queued writes and waitpid workers")
}
