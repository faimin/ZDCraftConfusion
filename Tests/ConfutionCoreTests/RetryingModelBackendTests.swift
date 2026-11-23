import Foundation
import Testing
@testable import ConfutionCore

private actor RetryFixture: ModelBackend {
    var calls: [GenerationRequest] = []
    let failures: Int
    let error: any Error & Sendable
    let partial: Bool
    let truncated: Bool

    init(failures: Int, error: any Error & Sendable = ModelTransportError.httpStatus(503), partial: Bool = false, truncated: Bool = false) {
        self.failures = failures; self.error = error; self.partial = partial; self.truncated = truncated
    }
    func listModels() async throws -> [ModelDescriptor] { [] }
    nonisolated func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { await self.respond(request, continuation) }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }
    func respond(_ request: GenerationRequest, _ continuation: AsyncThrowingStream<GenerationEvent, Error>.Continuation) {
        calls.append(request)
        if partial { continuation.yield(.text("partial")) }
        if calls.count <= failures { continuation.finish(throwing: error); return }
        continuation.yield(.text("replacement"))
        if !truncated { continuation.yield(.finished) }
        continuation.finish()
    }
}

private actor RetryWaits {
    var values: [Duration] = []
    func record(_ duration: Duration) { values.append(duration) }
}

struct RetryingModelBackendTests {
    @Test func scheduledGenerationDoesNotReachTransportWhileQueuedAndCancellationReleasesQueue() async throws {
        let scheduler = ProviderRequestScheduler()
        let id = UUID()
        let held = try await scheduler.acquire(providerID: id, policy: .init())
        let fixture = RetryFixture(failures: 0)
        let backend = ScheduledModelBackend(backend: fixture, providerID: id, policy: .init(), scheduler: scheduler)
        let task = Task { for try await _ in backend.generate(request) {} }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await fixture.calls.isEmpty)
        task.cancel()
        // AsyncThrowingStream cancellation may end iteration normally; it must
        // still cancel admission and never reach the transport.
        _ = try? await task.value
        #expect(await fixture.calls.isEmpty)
        await scheduler.release(held)
        for try await _ in backend.generate(request) {}
        #expect(await fixture.calls.count == 1)
        // Completion released the permit, allowing another generation.
        for try await _ in backend.generate(request) {}
        #expect(await fixture.calls.count == 2)
    }

    @Test func scheduledFailureSetsSharedCooldownBeforeReleasingPermit() async throws {
        let scheduler = ProviderRequestScheduler()
        let id = UUID()
        let fixture = RetryFixture(failures: 1, error: ModelTransportError.retryableStatus(429, retryAfter: 0.05))
        let backend = ScheduledModelBackend(backend: fixture, providerID: id, policy: .init(), scheduler: scheduler)
        let clock = ContinuousClock(), start = ContinuousClock.now
        await #expect(throws: ModelTransportError.self) { for try await _ in backend.generate(request) {} }
        for try await _ in backend.generate(request) {}
        #expect(start.duration(to: clock.now) >= .milliseconds(50))
    }

    @Test func jitterAddsBoundedSpreadWithoutShorteningServerWait() async throws {
        for (sample, expected) in [(0.0, [1.0, 2.0]), (0.5, [1.25, 2.5]), (1.0, [1.5, 3.0])] {
            let waits = RetryWaits()
            let backend = RetryingModelBackend(backend: RetryFixture(failures: 2), sleep: { await waits.record($0) }, randomUnit: { sample })
            for try await _ in backend.generate(request) {}
            #expect(await waits.values == expected.map { Duration.seconds($0) })
        }
        for (server, expected) in [(7.0, 7.5), (59.9, 60.0), (60.0, 60.0)] {
            let waits = RetryWaits()
            let backend = RetryingModelBackend(backend: RetryFixture(failures: 1, error: ModelTransportError.retryableStatus(429, retryAfter: server)),
                sleep: { await waits.record($0) }, randomUnit: { 1 })
            for try await _ in backend.generate(request) {}
            #expect(await waits.values == [.seconds(expected)])
        }
    }

    @Test func invalidRandomSamplesFailClosedBeforeAnotherAttempt() async {
        for sample in [Double.nan, Double.infinity, -0.1, 1.1] {
            let fixture = RetryFixture(failures: 10)
            let waits = RetryWaits()
            let backend = RetryingModelBackend(backend: fixture, sleep: { await waits.record($0) }, randomUnit: { sample })
            await #expect(throws: (any Error).self) { for try await _ in backend.generate(request) {} }
            #expect(await fixture.calls.count == 1)
            #expect(await waits.values.isEmpty)
        }
    }

    @Test func partialOutputDoesNotConsultJitterOrReplaceOriginalFailure() async {
        let fixture = RetryFixture(failures: 10, partial: true)
        let waits = RetryWaits()
        let backend = RetryingModelBackend(backend: fixture, sleep: { await waits.record($0) }, randomUnit: { .nan })
        do {
            for try await _ in backend.generate(request) {}
            Issue.record("Expected original failure")
        } catch ModelTransportError.httpStatus(let code) { #expect(code == 503) }
        catch { Issue.record("Jitter must not replace partial-stream error") }
        #expect(await fixture.calls.count == 1)
        #expect(await waits.values.isEmpty)
    }
    @Test func honorsBoundedRetryAfterAndDoesNotRetryLongWaitOrPartialOutput() async throws {
        let fixture = RetryFixture(failures: 1, error: ModelTransportError.retryableStatus(429, retryAfter: 7))
        let waits = RetryWaits()
        let backend = RetryingModelBackend(backend: fixture, sleep: { await waits.record($0) })
        for try await _ in backend.generate(request) {}
        #expect(await waits.values == [.seconds(7)])
        for (delay, partial) in [(61.0, false), (7.0, true)] {
            let rejected = RetryFixture(failures: 10, error: ModelTransportError.retryableStatus(503, retryAfter: delay), partial: partial)
            await #expect(throws: (any Error).self) {
                for try await _ in RetryingModelBackend(backend: rejected, sleep: { _ in }).generate(request) {}
            }
            #expect(await rejected.calls.count == 1)
        }
        for (code, delay) in [(401, 3.0), (500, 3.0), (503, Double.nan), (429, -1.0)] {
            let rejected = RetryFixture(failures: 10, error: ModelTransportError.retryableStatus(code, retryAfter: delay))
            await #expect(throws: (any Error).self) {
                for try await _ in RetryingModelBackend(backend: rejected, sleep: { _ in }).generate(request) {}
            }
            #expect(await rejected.calls.count == 1)
        }
    }

    @Test func parsesRetryAfterSecondsDatesAndRejectsMalformedHeaders() {
        let now = Date(timeIntervalSince1970: 0)
        #expect(RetryAfter.parse("12", now: now) == 12)
        #expect(RetryAfter.parse("Thu, 01 Jan 1970 00:00:30 GMT", now: now) == 30)
        #expect(RetryAfter.parse("Thu, 01 Jan 1970 00:00:00 GMT", now: Date(timeIntervalSince1970: 5)) == 0)
        for value in ["-1", "1.5", "NaN", "1, 2", String(repeating: "9", count: 300)] { #expect(RetryAfter.parse(value, now: now) == nil) }
    }
    private func waitForSignal(_ stream: AsyncStream<Void>) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { for await _ in stream { return }; throw CancellationError() }
            group.addTask { try await Task.sleep(for: .seconds(5)); throw URLError(.timedOut) }
            defer { group.cancelAll() }
            try await group.next()
        }
    }
    private let request = GenerationRequest(modelID: "fixed-model", systemPrompt: "fixed-template", input: "synthetic")

    @Test func transientRecoveryPreservesRequestAndBackoff() async throws {
        let fixture = RetryFixture(failures: 2)
        let waits = RetryWaits()
        let backend = RetryingModelBackend(backend: fixture, sleep: { await waits.record($0) })
        var events: [GenerationEvent] = []
        for try await event in backend.generate(request) { events.append(event) }
        #expect(events == [.text("replacement"), .finished])
        let calls = await fixture.calls
        #expect(calls.count == 3)
        #expect(calls.allSatisfy { $0.modelID == "fixed-model" && $0.systemPrompt == "fixed-template" && $0.input == "synthetic" })
        #expect(await waits.values == [.seconds(1), .seconds(2)])
    }

    @Test func transientExhaustionStopsAfterThreeAttempts() async {
        let fixture = RetryFixture(failures: 100)
        let backend = RetryingModelBackend(backend: fixture, sleep: { _ in })
        await #expect(throws: ModelTransportError.self) { for try await _ in backend.generate(request) {} }
        #expect(await fixture.calls.count == 3)
    }

    @Test func permanentAndAmbiguousFailuresAreNotRetried() async {
        let errors: [any Error & Sendable] = [ModelTransportError.httpStatus(401), ModelTransportError.httpStatus(500),
            ModelTransportError.truncatedStream, ProviderError.invalidResponse, URLError(.timedOut), URLError(.networkConnectionLost)]
        for error in errors {
            let fixture = RetryFixture(failures: 10, error: error)
            let backend = RetryingModelBackend(backend: fixture, sleep: { _ in })
            await #expect(throws: (any Error).self) { for try await _ in backend.generate(request) {} }
            #expect(await fixture.calls.count == 1)
        }
    }

    @Test func partialTextIsNotRetriedOrCombined() async {
        let fixture = RetryFixture(failures: 10, partial: true)
        let backend = RetryingModelBackend(backend: fixture, sleep: { _ in })
        var events: [GenerationEvent] = []
        do { for try await event in backend.generate(request) { events.append(event) }; Issue.record("Expected error") } catch {}
        #expect(events == [.text("partial")])
        #expect(await fixture.calls.count == 1)
    }

    @Test func eofWithoutCompletionFails() async {
        let fixture = RetryFixture(failures: 0, truncated: true)
        await #expect(throws: ModelTransportError.self) { for try await _ in RetryingModelBackend(backend: fixture).generate(request) {} }
        #expect(await fixture.calls.count == 1)
    }

    @Test func preCancelledRequestDoesNotStartBackend() async {
        let fixture = RetryFixture(failures: 0)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            for try await _ in RetryingModelBackend(backend: fixture).generate(request) {}
        }
        _ = await task.result
        #expect(await fixture.calls.isEmpty)
    }

    @Test func cancellationDuringBackoffStopsNextAttempt() async throws {
        let fixture = RetryFixture(failures: 10)
        let signal = AsyncStream<Void>.makeStream()
        let stopped = AsyncStream<Void>.makeStream()
        let backend = RetryingModelBackend(backend: fixture, sleep: { _ in
            defer { stopped.continuation.yield(()) }
            signal.continuation.yield(())
            try await Task.sleep(for: .seconds(60))
        })
        let task = Task { for try await _ in backend.generate(request) {} }
        defer { task.cancel(); signal.continuation.finish(); stopped.continuation.finish() }
        try await waitForSignal(signal.stream)
        task.cancel()
        _ = await task.result
        try await waitForSignal(stopped.stream)
        #expect(await fixture.calls.count == 1)
    }
}
