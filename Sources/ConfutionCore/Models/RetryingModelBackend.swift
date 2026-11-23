import Foundation

/// Same provider and immutable request, at most three attempts. Partial output
/// and ambiguous failures are terminal; discovery is forwarded without retry.
public struct RetryingModelBackend: ModelBackend {
    private let backend: any ModelBackend
    private let sleep: @Sendable (Duration) async throws -> Void
    private let randomUnit: @Sendable () -> Double

    public init(backend: any ModelBackend) {
        self.backend = backend
        sleep = { try await Task.sleep(for: $0) }
        randomUnit = { Double.random(in: 0...1) }
    }

    init(backend: any ModelBackend, sleep: @escaping @Sendable (Duration) async throws -> Void,
         randomUnit: @escaping @Sendable () -> Double = { 0 }) {
        self.backend = backend
        self.sleep = sleep
        self.randomUnit = randomUnit
    }

    public func listModels() async throws -> [ModelDescriptor] {
        try Task.checkCancellation()
        return try await backend.listModels()
    }

    public func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        let wasCancelled = Task.isCancelled
        return AsyncThrowingStream(bufferingPolicy: .bufferingOldest(256)) { continuation in
            let task = Task {
                do {
                    if wasCancelled { throw CancellationError() }
                    for attempt in 0..<3 {
                        try Task.checkCancellation()
                        var receivedEvent = false
                        do {
                            for try await event in backend.generate(request) {
                                try Task.checkCancellation()
                                receivedEvent = true
                                switch continuation.yield(event) {
                                case .enqueued: break
                                case .dropped: throw ModelTransportError.slowConsumer
                                case .terminated: throw CancellationError()
                                @unknown default: throw ModelTransportError.slowConsumer
                                }
                                if event == .finished { continuation.finish(); return }
                            }
                            throw ModelTransportError.truncatedStream
                        } catch {
                            try Task.checkCancellation()
                            guard !receivedEvent, attempt < 2, Self.isTransient(error) else { throw error }
                            let baseline = Double(attempt == 0 ? 1 : 2)
                            var delay = baseline
                            if case ModelTransportError.retryableStatus(_, let seconds) = error {
                                guard seconds.isFinite, seconds >= 0, seconds <= 60 else { throw error }
                                delay = max(baseline, seconds)
                            }
                            // Additive jitter never undercuts Retry-After or
                            // base backoff. Cap spread, not the server minimum.
                            let sample = randomUnit()
                            guard sample.isFinite, (0...1).contains(sample) else { throw ProviderError.invalidConfiguration }
                            delay = min(60, delay + baseline * 0.5 * sample)
                            try await sleep(.seconds(delay))
                        }
                    }
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private static func isTransient(_ error: any Error) -> Bool {
        if case ModelTransportError.httpStatus(let code) = error {
            return [429, 502, 503, 504].contains(code)
        }
        if case ModelTransportError.retryableStatus(let code, _) = error { return [429, 502, 503, 504].contains(code) }
        if let error = error as? URLError {
            return [.cannotFindHost, .dnsLookupFailed, .cannotConnectToHost].contains(error.code)
        }
        return false
    }
}
