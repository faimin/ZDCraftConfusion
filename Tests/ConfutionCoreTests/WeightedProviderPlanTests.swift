import Foundation
import Testing
@testable import ConfutionCore

struct WeightedProviderPlanTests {
    private func provider(_ name: String) -> ProviderConfiguration {
        .init(name: name, kind: .openAI, baseURL: URL(string: "https://example.invalid/v1")!, modelID: name)
    }

    @Test func exactAssignmentsAreWeightedStableAndNeverDuplicated() throws {
        let a = provider("a"), b = provider("b")
        let choices = [WeightedProvider(provider: a, weight: 3), WeightedProvider(provider: b, weight: 1)]
        let paths = (0..<12).map { String(format: "%02d.swift", $0) }
        let plan = try WeightedProviderPlan.assign(paths: paths.reversed(), providers: choices)
        #expect(plan.map(\.paths.count) == [9, 3])
        #expect(Set(plan.flatMap(\.paths)) == Set(paths))
        #expect(plan.flatMap(\.paths).count == paths.count)
        let repeated = try WeightedProviderPlan.assign(paths: paths, providers: choices)
        #expect(plan.map(\.paths) == repeated.map(\.paths))
        #expect(plan.map(\.provider.id) == [a.id, b.id])
    }

    @Test func ambiguousAndUnboundedInputsAreRefused() throws {
        let a = provider("a")
        for weight in [0, -1, 101, Int.max] {
            #expect(throws: (any Error).self) { try WeightedProviderPlan.assign(paths: ["A.swift"], providers: [.init(provider: a, weight: weight)]) }
        }
        #expect(throws: (any Error).self) { try WeightedProviderPlan.assign(paths: ["A.swift"], providers: [.init(provider: a, weight: 1), .init(provider: a, weight: 2)]) }
        for paths in [[], ["A.swift", "A.swift"], ["../A.swift"], ["/A.swift"], ["A//B.swift"], ["A\0.swift"]] {
            #expect(throws: (any Error).self) { try WeightedProviderPlan.assign(paths: paths, providers: [.init(provider: a, weight: 1)]) }
        }
    }
}
