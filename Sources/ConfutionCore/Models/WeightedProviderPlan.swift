import Foundation

public struct WeightedProvider: Sendable {
    public let provider: ProviderConfiguration
    public let weight: Int

    public init(provider: ProviderConfiguration, weight: Int) {
        self.provider = provider
        self.weight = weight
    }
}

public struct ProviderPathAssignment: Sendable {
    public let provider: ProviderConfiguration
    public let paths: [String]
}

/// Exact precomputed destinations for review, not a failover policy.
public enum WeightedProviderPlan {
    public static func assign(paths: [String], providers: [WeightedProvider]) throws -> [ProviderPathAssignment] {
        guard (1...16).contains(providers.count), (1...20_000).contains(paths.count),
              Set(paths).count == paths.count,
              Set(providers.map(\.provider.id)).count == providers.count,
              providers.allSatisfy({ (1...100).contains($0.weight) }),
              paths.allSatisfy({ path in
                  !path.hasPrefix("/") && !path.contains("\0") && path.utf8.count <= 4096 &&
                  path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
              }) else { throw ProviderError.invalidConfiguration }
        for item in providers { try item.provider.validate() }
        let total = providers.reduce(0) { $0 + $1.weight }
        var scores = Array(repeating: 0, count: providers.count)
        var assigned = Array(repeating: [String](), count: providers.count)
        for path in paths.sorted() {
            try Task.checkCancellation()
            for index in providers.indices { scores[index] += providers[index].weight }
            var winner = 0
            for index in providers.indices where scores[index] > scores[winner] { winner = index }
            scores[winner] -= total
            assigned[winner].append(path)
        }
        return providers.indices.compactMap { index in
            assigned[index].isEmpty ? nil : .init(provider: providers[index].provider, paths: assigned[index])
        }
    }
}
