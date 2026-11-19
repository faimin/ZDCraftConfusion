import Foundation
import Testing
@testable import ConfutionCore

struct HTTPModelSocketTests {
    @Test func realLoopbackStreamsAndRefusesRedirects() async throws {
        let fixture = try LoopbackFixture()
        defer { fixture.stop() }
        let backend = fixture.backend(path: "v1")
        #expect(try await backend.listModels().map(\.id) == ["socket-fixture"])
        var events: [GenerationEvent] = []
        for try await event in backend.generate(.init(modelID: "fixture", systemPrompt: "synthetic", input: "synthetic")) { events.append(event) }
        #expect(events == [.text("你好"), .finished])
        do {
            _ = try await fixture.backend(path: "redirect").listModels()
            Issue.record("Redirect unexpectedly followed")
        } catch ModelTransportError.httpStatus(let status) { #expect(status == 302) }
    }

    @Test func realLoopbackCancellationStopsBeforeTerminalEvent() async throws {
        let fixture = try LoopbackFixture()
        defer { fixture.stop() }
        let backend = fixture.backend(path: "slow")
        let task = Task {
            var receivedText = false
            do {
                for try await event in backend.generate(.init(modelID: "fixture", systemPrompt: "synthetic", input: "synthetic")) {
                    #expect(event != .finished)
                    if case .text = event {
                        receivedText = true
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                }
            } catch { #expect(receivedText) }
            #expect(receivedText)
        }
        await task.value
    }
}

private final class LoopbackFixture {
    let process = Process()
    let port: Int

    init() throws {
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/http_fixture.py").path]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        var line = Data()
        while let byte = try pipe.fileHandleForReading.read(upToCount: 1), !byte.isEmpty, byte != Data([10]) { line.append(byte) }
        guard let text = String(data: line, encoding: .utf8), let port = Int(text) else {
            process.terminate()
            throw ProviderError.invalidResponse
        }
        self.port = port
    }

    func backend(path: String) -> HTTPModelBackend {
        HTTPModelBackend(provider: .init(name: "Socket fixture", kind: .lmStudio,
            baseURL: URL(string: "http://127.0.0.1:\(port)/\(path)")!, modelID: "fixture"), credential: nil)
    }

    func stop() {
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }
}
