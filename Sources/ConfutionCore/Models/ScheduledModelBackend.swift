import Foundation

/// One admission per transport attempt. Wrap this inside RetryingModelBackend
/// so retries also respect the process-wide provider queue and cooldown.
public struct ScheduledModelBackend: ModelBackend {
    private let backend: any ModelBackend
    private let providerID: UUID
    private let policy: ProviderSchedulingPolicy
    private let scheduler: ProviderRequestScheduler

    public init(backend: any ModelBackend, providerID: UUID, policy: ProviderSchedulingPolicy,
                scheduler: ProviderRequestScheduler = .shared) {
        self.backend = backend
        self.providerID = providerID
        self.policy = policy
        self.scheduler = scheduler
    }

    public func listModels() async throws -> [ModelDescriptor] {
        let permit = try await scheduler.acquire(providerID: providerID, policy: policy)
        do {
            try Task.checkCancellation()
            let models = try await backend.listModels()
            await scheduler.release(permit)
            return models
        } catch {
            await recordCooldown(error)
            await scheduler.release(permit)
            throw error
        }
    }

    public func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        let cancelled = Task.isCancelled
        return AsyncThrowingStream(bufferingPolicy: .bufferingOldest(256)) { continuation in
            let task = Task {
                do {
                    if cancelled { throw CancellationError() }
                    let permit = try await scheduler.acquire(providerID: providerID, policy: policy)
                    do {
                        try Task.checkCancellation()
                        var finished = false
                        for try await event in backend.generate(request) {
                            try Task.checkCancellation()
                            switch continuation.yield(event) {
                            case .enqueued: break
                            case .dropped: throw ModelTransportError.slowConsumer
                            case .terminated: throw CancellationError()
                            @unknown default: throw ModelTransportError.slowConsumer
                            }
                            if event == .finished { finished = true; break }
                        }
                        guard finished else { throw ModelTransportError.truncatedStream }
                        await scheduler.release(permit)
                        continuation.finish()
                    } catch {
                        await recordCooldown(error)
                        await scheduler.release(permit)
                        throw error
                    }
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private func recordCooldown(_ error: any Error) async {
        var delay: Double?
        if case ModelTransportError.retryableStatus(let code, let seconds) = error,
           [429, 502, 503, 504].contains(code), seconds.isFinite, seconds >= 0 {
            // Long server requests are terminal to the retry layer; still pause
            // other requests for this bounded window, not an unbounded task.
            delay = min(60, seconds)
        } else if case ModelTransportError.httpStatus(let code) = error,
                  [429, 502, 503, 504].contains(code) { delay = 1 }
        if let delay { try? await scheduler.cooldown(providerID: providerID, seconds: delay) }
    }
}
