import Testing
@testable import ConfutionCore

struct InjectionPathFilterTests {
    @Test func embeddedCRLFIsRejectedAsScalarsNotCharacters() throws {
        #expect(throws: (any Error).self) {
            try SwiftInjectionPlan.select(paths: [], percent: 0, seed: 1,
                includingPatterns: ["Sources/A\r\nB.swift"])
        }
    }

    @Test func aggregateMatchingBudgetRefusesRatherThanReturningPartialPlan() throws {
        let paths = (0..<1000).map { "Sources/\(String(repeating: "a", count: 100))\($0).swift" }
        let pattern = "Sources/" + String(repeating: "?", count: 100) + "*.swift"
        #expect(throws: (any Error).self) {
            try SwiftInjectionPlan.select(paths: paths, percent: 100, seed: 42, includingPatterns: [pattern])
        }
        #expect(try SwiftInjectionPlan.select(paths: ["A/B/C.swift", "A/C.swift", "C.swift", "a/C.swift"], percent: 100, seed: 1,
            includingPatterns: ["A/**/C.swift"]) == ["A/B/C.swift", "A/C.swift"])
        #expect(try SwiftInjectionPlan.select(paths: ["A/B/C.swift", "A/C.swift"], percent: 100, seed: 1,
            includingPatterns: ["A/*.swift"]) == ["A/C.swift"])
    }

    @Test func componentGlobsFilterBeforeDeterministicRatioRanking() throws {
        let paths = ["Main.swift", "Sources/A.swift", "Sources/Nested/B.swift", "Sources/Nested/BTests.swift", "Sources/猫.swift", "Sources/AB.swift", "Other/A.swift", "Sources/OC.m"]
        let selected = try SwiftInjectionPlan.select(paths: paths, percent: 100, seed: 42,
            includingPatterns: ["Sources/**/*.swift"], excludingPatterns: ["**/*Tests.swift", "**/AB.swift"])
        #expect(selected == ["Sources/A.swift", "Sources/Nested/B.swift", "Sources/猫.swift"])
        #expect(try SwiftInjectionPlan.select(paths: paths, percent: 100, seed: 42,
            includingPatterns: ["Sources/?.swift"]) == ["Sources/A.swift", "Sources/猫.swift"])
        #expect(try SwiftInjectionPlan.select(paths: paths, percent: 100, seed: 42,
            includingPatterns: ["**/Main.swift"]) == ["Main.swift"])
        let half = try SwiftInjectionPlan.select(paths: paths, percent: 50, seed: 42,
            includingPatterns: ["Sources/**/*.swift"], excludingPatterns: ["**/*Tests.swift", "**/AB.swift"])
        #expect(half == (try SwiftInjectionPlan.select(paths: selected, percent: 50, seed: 42)))
        #expect(half == (try SwiftInjectionPlan.select(paths: paths.reversed(), percent: 50, seed: 42,
            includingPatterns: ["Sources/**/*.swift"], excludingPatterns: ["**/*Tests.swift", "**/AB.swift"])))
        #expect(try SwiftInjectionPlan.select(paths: paths, percent: 100, seed: 42,
            includeObjectiveC: true, includingPatterns: ["**/*.m"]) == ["Sources/OC.m"])
        #expect(try SwiftInjectionPlan.select(paths: paths, percent: 100, seed: 42,
            excludingPrefixes: ["Sources/"], includingPatterns: ["Sources/**"]).isEmpty)
    }

    @Test func malformedAndExcessiveFiltersRefuseEvenEmptyPlans() throws {
        for pattern in ["", "/A.swift", "../*.swift", "A//B", "A/", "A/**B", "A/***", "[AB].swift", "A\\B", "A\0.swift", String(repeating: "a", count: 257)] {
            #expect(throws: (any Error).self) {
                try SwiftInjectionPlan.select(paths: [], percent: 0, seed: 1, includingPatterns: [pattern])
            }
        }
        #expect(throws: (any Error).self) {
            try SwiftInjectionPlan.select(paths: [], percent: 0, seed: 1,
                includingPatterns: Array(repeating: "A", count: 33), excludingPatterns: Array(repeating: "B", count: 32))
        }
    }
}
