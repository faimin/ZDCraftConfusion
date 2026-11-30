import Foundation
import Testing
@testable import ConfutionCore

private actor RoutedBackend: ModelBackend {
    private(set) var inputs: [String] = []
    let failMarked: Bool
    init(failMarked: Bool) { self.failMarked = failMarked }
    func listModels() -> [ModelDescriptor] { [] }
    nonisolated func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let output = await self.record(request.input)
                continuation.yield(.text(output))
                continuation.yield(.finished)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    private func record(_ input: String) -> String {
        inputs.append(input)
        return failMarked && input.contains("fail") ? "" : input + "// refactored\n"
    }
}

struct WeightedCheckpointTests {
    private let first = ProviderConfiguration(name: "First", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "first")
    private let second = ProviderConfiguration(name: "Second", kind: .lmStudio, baseURL: URL(string: "http://localhost:1235/v1")!, modelID: "second")

    @Test func weightedRunCheckpointsEachDestinationAndResumesWithoutReassignment() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let names = ["A", "B", "C", "D", "E", "F"]
        for name in names {
            try project.write("\(name).swift", "func \(name.lowercased())() {}\n" + (["B", "E"].contains(name) ? "// fail\n" : ""))
        }
        let paths = names.map { "\($0).swift" }
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let store = RefactorCheckpointStore(directory: storage.url)
        let gate = WeightedRefactorConsentGate(checkpointStore: store)
        await #expect(throws: (any Error).self) {
            _ = try await WeightedRefactorConsentGate().prepare(snapshot: snapshot, paths: paths,
                providers: [.init(provider: first, weight: 1)], saveCheckpoint: true)
        }
        let approval = try await gate.prepare(snapshot: snapshot, paths: paths,
            providers: [.init(provider: first, weight: 1), .init(provider: second, weight: 1)], saveCheckpoint: true)
        #expect(approval.saveCheckpoint)
        let owner = Dictionary(uniqueKeysWithValues: approval.assignments.flatMap { a in a.paths.map { ($0, a.provider.id) } })
        let failing = Backends(failMarked: true)
        let result = try await gate.confirm(id: approval.id, backends: [first.id: failing.first, second.id: failing.second])
        #expect(result.failures.map(\.relativePath).sorted() == ["B.swift", "E.swift"])
        #expect(result.checkpointIDs.count == approval.assignments.count)
        for id in result.checkpointIDs {
            let summary = try await store.summary(id: id)
            let assignment = try #require(approval.assignments.first { $0.provider.id == summary.provenance.providerID })
            #expect(summary.paths == assignment.paths.sorted())
            #expect(summary.provenance.modelID == assignment.provider.modelID)
        }

        await #expect(throws: (any Error).self) {
            _ = try await gate.prepareResume(ids: result.checkpointIDs, snapshot: snapshot, providers: [first])
        }
        await #expect(throws: (any Error).self) {
            _ = try await gate.prepareResume(ids: result.checkpointIDs + result.checkpointIDs, snapshot: snapshot, providers: [first, second])
        }
        await #expect(throws: (any Error).self) {
            _ = try await gate.prepareResume(ids: result.checkpointIDs, snapshot: snapshot, providers: [first, second],
                protection: try RefactorProtection(symbols: ["a"]))
        }
        let resumed = try await gate.prepareResume(ids: result.checkpointIDs, snapshot: snapshot, providers: [second, first])
        #expect(resumed.restoredCandidates.map(\.replacement.relativePath).sorted() == ["A.swift", "C.swift", "D.swift", "F.swift"])
        for assignment in resumed.assignments {
            #expect(assignment.paths.allSatisfy { owner[$0] == assignment.provider.id })
        }
        #expect(resumed.assignments.flatMap(\.paths).sorted() == ["B.swift", "E.swift"])
        let healthy = Backends(failMarked: false)
        let final = try await gate.confirm(id: resumed.id, backends: [first.id: healthy.first, second.id: healthy.second])
        #expect(final.failures.isEmpty)
        #expect(final.candidates.map(\.replacement.relativePath).sorted() == paths)
        #expect(Set(final.checkpointIDs) == Set(result.checkpointIDs))
        let sent = await healthy.first.inputs + healthy.second.inputs
        #expect(sent.count == 2 && sent.allSatisfy { $0.contains("fail") })
        for candidate in final.candidates {
            #expect(candidate.provenance.providerID == owner[candidate.replacement.relativePath])
        }
    }
}

private struct Backends {
    let first: RoutedBackend
    let second: RoutedBackend
    init(failMarked: Bool) { first = RoutedBackend(failMarked: failMarked); second = RoutedBackend(failMarked: failMarked) }
}
