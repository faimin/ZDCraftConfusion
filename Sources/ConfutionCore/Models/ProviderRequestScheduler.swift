import Foundation

public struct ProviderSchedulingPolicy: Codable, Sendable, Equatable {
    public var maxConcurrent: Int
    public var minimumInterval: Double

    public init(maxConcurrent: Int = 1, minimumInterval: Double = 0) {
        self.maxConcurrent = maxConcurrent
        self.minimumInterval = minimumInterval
    }

    public func validate() throws {
        guard (1...8).contains(maxConcurrent), minimumInterval.isFinite,
              (0...60).contains(minimumInterval) else { throw ProviderError.invalidConfiguration }
    }
}

/// Process-local FIFO admission. Stores identities and timing only, never requests
/// or credentials. Cancellation is observed during bounded, cancellable waits.
public actor ProviderRequestScheduler {
    public static let shared = ProviderRequestScheduler()
    public struct Permit: Sendable {
        fileprivate let providerID: UUID
        fileprivate let id: UUID
    }
    private struct State {
        var policy: ProviderSchedulingPolicy
        var active: Set<UUID> = []
        var queue: [UUID] = []
        var nextStart: ContinuousClock.Instant
        var cooldown: ContinuousClock.Instant
    }
    private var states: [UUID: State] = [:]
    private let clock = ContinuousClock()

    public init() {}

    public func acquire(providerID: UUID, policy: ProviderSchedulingPolicy) async throws -> Permit {
        try Task.checkCancellation()
        try policy.validate()
        if var state = states[providerID] {
            guard state.policy == policy || (state.active.isEmpty && state.queue.isEmpty) else {
                throw ProviderError.invalidConfiguration
            }
            state.policy = policy
            states[providerID] = state
        } else {
            // Bounded registry; do not evict an identity and forget its cooldown.
            guard states.count < 1_000 else { throw ProviderError.invalidConfiguration }
            states[providerID] = State(policy: policy, nextStart: clock.now, cooldown: clock.now)
        }
        guard states[providerID]!.queue.count < 256 else { throw ProviderError.invalidConfiguration }
        let id = UUID()
        states[providerID]!.queue.append(id)
        do {
            while true {
                try Task.checkCancellation()
                let now = clock.now
                if var state = states[providerID], state.queue.first == id,
                   state.active.count < state.policy.maxConcurrent,
                   now >= state.nextStart, now >= state.cooldown {
                    state.queue.removeFirst()
                    state.active.insert(id)
                    state.nextStart = now.advanced(by: .seconds(state.policy.minimumInterval))
                    states[providerID] = state
                    return Permit(providerID: providerID, id: id)
                }
                try await Task.sleep(for: .milliseconds(10))
            }
        } catch {
            states[providerID]?.queue.removeAll { $0 == id }
            throw error
        }
    }

    public func release(_ permit: Permit) {
        states[permit.providerID]?.active.remove(permit.id)
    }

    public func cooldown(providerID: UUID, seconds: Double) throws {
        guard seconds.isFinite, (0...60).contains(seconds) else { throw ProviderError.invalidConfiguration }
        guard var state = states[providerID] else { return }
        state.cooldown = max(state.cooldown, clock.now.advanced(by: .seconds(seconds)))
        states[providerID] = state
    }
}
