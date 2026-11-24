import Foundation
import Testing
@testable import ConfutionCore

private final class RoutingBackend: ModelBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var inputs: [String] = []
    var received: [String] { lock.withLock { inputs } }
    func listModels() async throws -> [ModelDescriptor] { [] }
    func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        lock.withLock { inputs.append(request.input) }
        return AsyncThrowingStream { continuation in
            continuation.yield(.text(request.input + "\n// candidate"))
            continuation.yield(.finished)
            continuation.finish()
        }
    }
}

private struct UnavailableRoutingBackend: ModelBackend {
    func listModels() async throws -> [ModelDescriptor] { [] }
    func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { $0.finish(throwing: ProviderError.missingCredential) }
    }
}

struct WeightedRefactorConsentTests {
    @Test func destinationFailureNeverForwardsItsFileToAnotherProvider() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        try project.write("A.swift", "struct A {}")
        try project.write("B.swift", "struct B {}")
        let snapshot = try await ProjectScanner().scan(root: project.url)
        let choices = providers(), second = RoutingBackend()
        let gate = WeightedRefactorConsentGate()
        let consent = try await gate.prepare(snapshot: snapshot, paths: ["A.swift", "B.swift"], providers: choices)
        let backends: [UUID: any ModelBackend] = [choices[0].provider.id: UnavailableRoutingBackend(), choices[1].provider.id: second]
        let result = try await gate.confirm(id: consent.id, backends: backends)
        #expect(second.received == ["struct B {}"])
        #expect(result.candidates.map(\.replacement.relativePath) == ["B.swift"])
        #expect(result.failures.map(\.relativePath) == ["A.swift"])
    }

    @Test func replacementApprovalInvalidatesOldIDWithoutDiscardingNewScope() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        try project.write("A.swift", "struct A {}")
        let snapshot = try await ProjectScanner().scan(root: project.url)
        let choices = providers(), backend = RoutingBackend()
        let gate = WeightedRefactorConsentGate()
        let old = try await gate.prepare(snapshot: snapshot, paths: ["A.swift"], providers: choices)
        let fresh = try await gate.prepare(snapshot: snapshot, paths: ["A.swift"], providers: choices)
        await gate.discard(id: old.id)
        let backends: [UUID: any ModelBackend] = [choices[0].provider.id: backend]
        await #expect(throws: (any Error).self) { try await gate.confirm(id: old.id, backends: backends) }
        #expect(try await gate.confirm(id: fresh.id, backends: backends).candidates.count == 1)
        #expect(backend.received.count == 1)
    }

    private func providers() -> [WeightedProvider] {
        ["a", "b"].map { .init(provider: .init(name: $0, kind: .openAI,
            baseURL: URL(string: "https://example.invalid/\($0)")!, modelID: $0), weight: 1) }
    }

    @Test func confirmationUsesExactReviewedDestinationsAndIsOneShot() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        try project.write("A.swift", "struct A {}")
        try project.write("B.swift", "struct B {}")
        let snapshot = try await ProjectScanner().scan(root: project.url)
        let choices = providers(), a = RoutingBackend(), b = RoutingBackend()
        let backends: [UUID: any ModelBackend] = [choices[0].provider.id: a, choices[1].provider.id: b]
        let gate = WeightedRefactorConsentGate()
        let consent = try await gate.prepare(snapshot: snapshot, paths: ["A.swift", "B.swift"], providers: choices)
        #expect(a.received.isEmpty && b.received.isEmpty)
        #expect(consent.assignments.map(\.paths) == [["A.swift"], ["B.swift"]])
        let result = try await gate.confirm(id: consent.id, backends: backends)
        #expect(a.received == ["struct A {}"])
        #expect(b.received == ["struct B {}"])
        #expect(result.candidates.map(\.provenance.providerID) == choices.map(\.provider.id))
        await #expect(throws: (any Error).self) { try await gate.confirm(id: consent.id, backends: backends) }
    }

    @Test func changedScopeOrMissingDestinationBlocksBeforeAnyBackendCall() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        try project.write("A.swift", "struct A {}")
        try project.write("B.swift", "struct B {}")
        let snapshot = try await ProjectScanner().scan(root: project.url)
        let choices = providers(), a = RoutingBackend(), b = RoutingBackend()
        let backends: [UUID: any ModelBackend] = [choices[0].provider.id: a, choices[1].provider.id: b]
        let gate = WeightedRefactorConsentGate()
        var consent = try await gate.prepare(snapshot: snapshot, paths: ["A.swift", "B.swift"], providers: choices)
        await #expect(throws: (any Error).self) { try await gate.confirm(id: consent.id, backends: [choices[0].provider.id: a]) }
        consent = try await gate.prepare(snapshot: snapshot, paths: ["A.swift", "B.swift"], providers: choices)
        try project.write("B.swift", "mutated")
        await #expect(throws: (any Error).self) { try await gate.confirm(id: consent.id, backends: backends) }
        #expect(a.received.isEmpty && b.received.isEmpty)
        consent = try await gate.prepare(snapshot: snapshot, paths: ["A.swift"], providers: choices)
        await gate.discard(id: consent.id)
        await #expect(throws: (any Error).self) { try await gate.confirm(id: consent.id, backends: backends) }
    }
}
