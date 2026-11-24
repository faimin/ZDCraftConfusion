import Foundation
import Testing
@testable import ConfutionCore

@Suite(.serialized) struct SwiftInjectionTests {
    @Test func objectiveCPlanIsExplicitAndKeepsDefaultSwiftScope() throws {
        let paths = ["A.swift", "B.m", "C.mm", "Generated/D.m", "Header.h"]
        #expect(try SwiftInjectionPlan.select(paths: paths, percent: 100, seed: 42) == ["A.swift"])
        let plan = try SwiftInjectionPlan.select(paths: paths, percent: 100, seed: 42,
            excludingPrefixes: ["Generated/"], includeObjectiveC: true)
        #expect(Set(plan) == ["A.swift", "B.m"])
        #expect(plan == (try SwiftInjectionPlan.select(paths: paths.reversed(), percent: 100, seed: 42,
            excludingPrefixes: ["Generated/"], includeObjectiveC: true)))
    }
    @Test func seededRatioPlanFiltersAndIsIndependentOfSelectionOrder() throws {
        let paths = ["A.swift", "B.swift", "C.swift", "D.swift", "Generated/E.swift", "Other.dart"]
        let plan = try SwiftInjectionPlan.select(paths: paths, percent: 50, seed: 42, excludingPrefixes: ["Generated/"])
        #expect(plan.count == 2)
        #expect(Set(plan).isSubset(of: ["A.swift", "B.swift", "C.swift", "D.swift"]))
        #expect(plan == (try SwiftInjectionPlan.select(paths: paths.reversed(), percent: 50, seed: 42, excludingPrefixes: ["Generated/"])))
        #expect(try SwiftInjectionPlan.select(paths: paths, percent: 0, seed: 42).isEmpty)
        #expect(try SwiftInjectionPlan.select(paths: paths, percent: 100, seed: 42).count == 5)
        #expect(throws: (any Error).self) { try SwiftInjectionPlan.select(paths: paths, percent: 101, seed: 42) }
        #expect(throws: (any Error).self) { try SwiftInjectionPlan.select(paths: ["../A.swift"], percent: 100, seed: 42) }
    }
    @Test func compiledSyntheticProgramRetainsBehavior() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let original = Data("func answer() -> Int { 6 * 7 }\nprint(answer())\n".utf8)
        let candidate = try await SwiftInjection().generate(source: original, relativePath: "main.swift", seed: UInt64.max, complexity: 16)
        let file = directory.url.appendingPathComponent("main.swift")
        let binary = directory.url.appendingPathComponent("fixture")
        for data in [original, candidate.replacement.replacement] {
            try data.write(to: file)
            let compile = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
                arguments: ["swiftc", file.path, "-o", binary.path], directory: directory.url,
                environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"], maxOutputBytes: 65_536, timeout: .seconds(60))
            #expect(compile.exitCode == 0)
            let run = try await OwnedProcessRunner.run(executable: binary, arguments: [], directory: directory.url,
                environment: ["PATH": "/usr/bin:/bin"], maxOutputBytes: 4096, timeout: .seconds(5))
            #expect(run.exitCode == 0)
            #expect(run.output == Data("42\n".utf8))
        }
    }
    @Test func deterministicAppendPreservesBytesAndRejectsRepeat() async throws {
        let source = Data("struct Sample {} // trailing comment".utf8)
        let engine = SwiftInjection()
        let first = try await engine.generate(source: source, relativePath: "Sample.swift", seed: 42, complexity: 3)
        let second = try await engine.generate(source: source, relativePath: "Sample.swift", seed: 42, complexity: 3)
        #expect(first.replacement.replacement == second.replacement.replacement)
        #expect(first.replacement.replacement.starts(with: source))
        #expect(first.replacement.expectedOriginalSHA256 == FileDigest.sha256(source))
        #expect(try await SwiftSyntaxValidator().validate(first).status == .passed)
        let other = try await engine.generate(source: source, relativePath: "Sample.swift", seed: 43, complexity: 3)
        #expect(first.replacement.replacement != other.replacement.replacement)
        await #expect(throws: (any Error).self) {
            try await engine.generate(source: first.replacement.replacement, relativePath: "Sample.swift", seed: 99, complexity: 3)
        }
    }

    @Test func invalidInputNeverProducesCandidate() async throws {
        let engine = SwiftInjection()
        for (source, path, complexity) in [("struct {", "A.swift", 1), ("struct A {}", "A.dart", 1),
            ("struct A {}", "../A.swift", 1), ("struct A {}", "A.swift", 0), ("struct A {}", "A.swift", 17)] {
            await #expect(throws: (any Error).self) {
                try await engine.generate(source: Data(source.utf8), relativePath: path, seed: 1, complexity: complexity)
            }
        }
        await #expect(throws: (any Error).self) {
            try await engine.generate(source: Data(repeating: 65, count: 1_048_577), relativePath: "A.swift", seed: 1, complexity: 1)
        }
    }

    @Test func injectedCandidateAppliesOnceAndRestoresExactBytes() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let original = Data("struct Sample { let value = 42 }\n".utf8)
        let file = project.url.appendingPathComponent("Sample.swift")
        try original.write(to: file)
        let candidate = try await SwiftInjection().generate(source: original, relativePath: "Sample.swift", seed: 12, complexity: 2)
        let store = ChangeStore(storageDirectory: storage.url)
        let application = CandidateApplication(store: store)
        let approval = try await application.prepare(root: project.url, candidate: candidate,
            validation: SwiftSyntaxValidator().validate(candidate))
        #expect(try Data(contentsOf: file) == original)
        let transaction = try await application.confirm(id: approval.id)
        #expect(try Data(contentsOf: file) == candidate.replacement.replacement)
        try await store.restore(transactionID: transaction)
        #expect(try Data(contentsOf: file) == original)
    }
}
