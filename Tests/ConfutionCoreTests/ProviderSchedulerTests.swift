import Foundation
import Testing
@testable import ConfutionCore

private actor AdmissionObservation {
    var admitted = false
    func record() { admitted = true }
}

struct ProviderSchedulerTests {
    @Test func validatesLimitsAndReadsLegacyProvider() throws {
        for limit in [0, 9] {
            #expect(throws: ProviderError.self) { try ProviderSchedulingPolicy(maxConcurrent: limit).validate() }
        }
        for interval in [-1.0, Double.nan, Double.infinity, 61] {
            #expect(throws: ProviderError.self) { try ProviderSchedulingPolicy(minimumInterval: interval).validate() }
        }
        let provider = ProviderConfiguration(name: "test", kind: .openAI, baseURL: URL(string: "https://example.com")!, modelID: "model")
        let data = try JSONEncoder().encode(provider)
        let decoded = try JSONDecoder().decode(ProviderConfiguration.self, from: data)
        #expect(decoded.schedulingPolicy == ProviderSchedulingPolicy())
        var customized = provider
        customized.scheduling = .init(maxConcurrent: 3, minimumInterval: 2.5)
        #expect(try JSONDecoder().decode(ProviderConfiguration.self, from: JSONEncoder().encode(customized)) == customized)
        customized.scheduling = .init(maxConcurrent: 0)
        #expect(throws: ProviderError.self) { try customized.validate() }
    }

    @Test func queuedCancellationDoesNotConsumeOrLeakSlotAndProvidersAreIsolated() async throws {
        let scheduler = ProviderRequestScheduler()
        let a = UUID(), b = UUID()
        let first = try await scheduler.acquire(providerID: a, policy: .init())
        let queued = Task { try await scheduler.acquire(providerID: a, policy: .init()) }
        let independent = try await scheduler.acquire(providerID: b, policy: .init())
        queued.cancel()
        await #expect(throws: CancellationError.self) { try await queued.value }
        await scheduler.release(independent)
        await scheduler.release(first)
        // Duplicate release must not free a later request's slot.
        let next = try await scheduler.acquire(providerID: a, policy: .init())
        await scheduler.release(first)
        let observation = AdmissionObservation()
        let blocked = Task {
            let permit = try await scheduler.acquire(providerID: a, policy: .init())
            await observation.record()
            return permit
        }
        try await Task.sleep(for: .milliseconds(40))
        #expect(await observation.admitted == false)
        await scheduler.release(next)
        let timeout = Task { try await Task.sleep(for: .seconds(2)); blocked.cancel() }
        let released = try await blocked.value
        timeout.cancel()
        #expect(await observation.admitted)
        await scheduler.release(released)
    }

    @Test func spacingAndSharedCooldownDelayOtherRequests() async throws {
        let scheduler = ProviderRequestScheduler()
        let id = UUID()
        let clock = ContinuousClock()
        let start = clock.now
        let first = try await scheduler.acquire(providerID: id, policy: .init(maxConcurrent: 2, minimumInterval: 0.03))
        let second = try await scheduler.acquire(providerID: id, policy: .init(maxConcurrent: 2, minimumInterval: 0.03))
        #expect(start.duration(to: clock.now) >= .milliseconds(30))
        await scheduler.release(first)
        await scheduler.release(second)
        let cooled = clock.now
        try await scheduler.cooldown(providerID: id, seconds: 0.04)
        let third = try await scheduler.acquire(providerID: id, policy: .init())
        #expect(cooled.duration(to: clock.now) >= .milliseconds(40))
        await scheduler.release(third)
    }

    @Test func configuredConcurrencyAllowsTwoButNotThreeAndRejectsPolicyChangesWhileActive() async throws {
        let scheduler = ProviderRequestScheduler()
        let id = UUID()
        let policy = ProviderSchedulingPolicy(maxConcurrent: 2)
        let one = try await scheduler.acquire(providerID: id, policy: policy)
        let two = try await scheduler.acquire(providerID: id, policy: policy)
        await #expect(throws: ProviderError.self) { try await scheduler.acquire(providerID: id, policy: .init()) }
        let observation = AdmissionObservation()
        let third = Task {
            let permit = try await scheduler.acquire(providerID: id, policy: policy)
            await observation.record()
            return permit
        }
        try await Task.sleep(for: .milliseconds(40))
        #expect(await observation.admitted == false)
        await scheduler.release(one)
        let timeout = Task { try await Task.sleep(for: .seconds(2)); third.cancel() }
        let three = try await third.value
        timeout.cancel()
        #expect(await observation.admitted)
        await scheduler.release(three)
        await scheduler.release(two)
        let changed = try await scheduler.acquire(providerID: id, policy: .init())
        await scheduler.release(changed)
    }
}
