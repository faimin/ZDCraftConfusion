import Foundation
import Testing
@testable import ConfutionCore

private final class FixtureURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url!.path
        let status = path.contains("unauthorized") ? 401 : path.contains("limited") ? 429 : 200
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: path.contains("limited") ? ["Retry-After": "9"] : nil)!, cacheStoragePolicy: .notAllowed)
        let body: String
        if path.hasSuffix("/models") { body = "{\"data\":[{\"id\":\"fixture\"}]}" }
        else if path.contains("ollama") { body = "{\"message\":{\"content\":\"你好\"},\"done\":false}\n{\"done\":true}\n" }
        else { body = "data: {\"choices\":[{\"delta\":{\"content\":\"你好\"}}]}\n\n" + (path.contains("truncated") ? "" : "data: [DONE]\n\n") }
        for byte in body.utf8 { client?.urlProtocol(self, didLoad: Data([byte])) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct HTTPModelBackendTests {
    @Test func preservesOnlyNumericRetryAfterForRetryableHTTPStatus() async {
        do {
            for try await _ in backend(path: "limited").generate(.init(modelID: "fixture", systemPrompt: "s", input: "synthetic")) {}
            Issue.record("Expected rate limit")
        } catch ModelTransportError.retryableStatus(let status, let delay) {
            #expect(status == 429)
            #expect(delay == 9)
        } catch { Issue.record("Expected typed retry metadata") }
    }
    private func backend(path: String = "v1", kind: ProviderKind = .lmStudio, limit: Int = 1_048_576) -> HTTPModelBackend {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureURLProtocol.self]
        return HTTPModelBackend(provider: .init(name: "Fixture", kind: kind, baseURL: URL(string: "http://localhost/\(path)")!, modelID: "fixture"), credential: nil, configuration: config, maxResponseBytes: limit)
    }

    @Test func listsModelsAndDecodesFragmentedSSE() async throws {
        let backend = backend()
        #expect(try await backend.listModels().map(\.id) == ["fixture"])
        #expect(try await backend.listModels().allSatisfy { !$0.canGenerate })
        var events: [GenerationEvent] = []
        for try await event in backend.generate(.init(modelID: "fixture", systemPrompt: "s", input: "synthetic")) { events.append(event) }
        #expect(events == [.text("你好"), .finished])
    }

    @Test func decodesNativeOllamaNDJSON() async throws {
        var events: [GenerationEvent] = []
        for try await event in backend(path: "ollama", kind: .ollama).generate(.init(modelID: "fixture", systemPrompt: "s", input: "synthetic")) { events.append(event) }
        #expect(events == [.text("你好"), .finished])
    }

    @Test func rejectsTruncatedHTTPErrorAndOversizedResponses() async throws {
        for backend in [backend(path: "truncated"), backend(path: "unauthorized"), backend(limit: 16)] {
            var finished = false
            await #expect(throws: (any Error).self) {
                for try await event in backend.generate(.init(modelID: "fixture", systemPrompt: "s", input: "synthetic")) {
                    if event == .finished { finished = true }
                }
            }
            #expect(!finished)
        }
    }

    @Test func cancelledCallerDoesNotReportSuccess() async throws {
        let backend = backend()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            for try await _ in backend.generate(.init(modelID: "fixture", systemPrompt: "s", input: "synthetic")) {}
            try Task.checkCancellation()
        }
        await #expect(throws: (any Error).self) { try await task.value }
    }
}
