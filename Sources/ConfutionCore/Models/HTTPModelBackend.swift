import Foundation

public enum ModelTransportError: Error, Sendable {
    case httpStatus(Int), responseLimit, truncatedStream, slowConsumer
    case retryableStatus(Int, retryAfter: Double)
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// One explicitly configured provider; never falls back to another service.
public final class HTTPModelBackend: ModelBackend, Sendable {
    private let provider: ProviderConfiguration
    private let credential: String?
    private let session: URLSession
    private let limit: Int

    public init(provider: ProviderConfiguration, credential: String?, configuration: URLSessionConfiguration = .ephemeral, maxResponseBytes: Int = 8_388_608) {
        self.provider = provider
        self.credential = credential
        self.limit = max(1, maxResponseBytes)
        let config = configuration.copy() as! URLSessionConfiguration
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 600
        session = URLSession(configuration: config, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    public func listModels() async throws -> [ModelDescriptor] {
        try Task.checkCancellation()
        var request = try AIWireProtocol.generationRequest(provider: provider,
            request: .init(modelID: provider.modelID, systemPrompt: "", input: ""), credential: credential)
        request.url = provider.baseURL.appending(path: provider.kind == .ollama ? "api/tags" : "models")
        request.httpMethod = "GET"
        request.httpBody = nil
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        try validate(response)
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < limit else { throw ModelTransportError.responseLimit }
            data.append(byte)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ProviderError.invalidResponse }
        let key = [.ollama, .gemini].contains(provider.kind) ? "models" : "data"
        guard let entries = object[key] as? [[String: Any]] else { throw ProviderError.invalidResponse }
        return try entries.map { entry in
            let idKey = provider.kind == .ollama ? "name" : provider.kind == .gemini ? "name" : "id"
            guard var id = entry[idKey] as? String, !id.isEmpty else { throw ProviderError.invalidResponse }
            if provider.kind == .gemini, id.hasPrefix("models/") { id.removeFirst(7) }
            // Discovery alone is not a successful generation probe.
            return ModelDescriptor(id: id, name: entry["displayName"] as? String ?? id, source: provider.name, canGenerate: false)
        }
    }

    public func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        let wasCancelled = Task.isCancelled
        return AsyncThrowingStream(bufferingPolicy: .bufferingOldest(256)) { continuation in
            let task = Task {
                do {
                    if wasCancelled { throw CancellationError() }
                    try Task.checkCancellation()
                    let wire = try AIWireProtocol.generationRequest(provider: provider, request: request, credential: credential)
                    let (bytes, response) = try await session.bytes(for: wire)
                    defer { bytes.task.cancel() }
                    try validate(response)
                    var decoder = SSEDecoder()
                    var line = Data()
                    var count = 0
                    func emit(_ events: [GenerationEvent]) throws -> Bool {
                        for event in events {
                            try Task.checkCancellation()
                            switch continuation.yield(event) {
                            case .dropped: throw ModelTransportError.slowConsumer
                            case .terminated: throw CancellationError()
                            case .enqueued: break
                            @unknown default: throw ModelTransportError.slowConsumer
                            }
                            if event == .finished { return true }
                        }
                        return false
                    }
                    for try await byte in bytes {
                        try Task.checkCancellation()
                        guard count < limit else { throw ModelTransportError.responseLimit }
                        count += 1
                        if provider.kind == .ollama {
                            if byte == 10 {
                                if !line.isEmpty {
                                    guard let text = String(data: line, encoding: .utf8) else { throw ProviderError.invalidResponse }
                                    if try emit(AIWireProtocol.decode(event: .init(event: nil, data: text), kind: .ollama)) {
                                        continuation.finish(); return
                                    }
                                }
                                line.removeAll(keepingCapacity: true)
                            } else {
                                guard line.count < 1_048_576 else { throw ModelTransportError.responseLimit }
                                line.append(byte)
                            }
                        } else {
                            for event in try decoder.append(Data([byte])) {
                                if try emit(AIWireProtocol.decode(event: event, kind: provider.kind)) {
                                    continuation.finish(); return
                                }
                            }
                        }
                    }
                    // Require framed protocol completion, not a best-effort EOF flush.
                    throw ModelTransportError.truncatedStream
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private func validate(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { throw ProviderError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else {
            if [429, 502, 503, 504].contains(response.statusCode),
               let header = response.value(forHTTPHeaderField: "Retry-After"), let delay = RetryAfter.parse(header) {
                throw ModelTransportError.retryableStatus(response.statusCode, retryAfter: delay)
            }
            throw ModelTransportError.httpStatus(response.statusCode)
        }
    }
}
