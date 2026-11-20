import Foundation
import Testing
@testable import ConfutionCore

private struct ConsentBackend: ModelBackend {
    func listModels() async throws -> [ModelDescriptor] { [] }
    func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.text("struct Changed {}\n"))
            continuation.yield(.finished)
            continuation.finish()
        }
    }
}

struct RefactorConsentTests {
    @Test func checkpointProgressChangedAfterApprovalBlocksTransmission() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.swift", "original A")
        try project.write("B.swift", "original B")
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "fixture")
        let provenance = CandidateProvenance(providerID: provider.id, modelID: provider.modelID, templateVersion: "refactor-v1")
        let store = RefactorCheckpointStore(directory: storage.url)
        let id = try await store.create(snapshot: snapshot, paths: ["A.swift", "B.swift"], provenance: provenance)
        let gate = RefactorConsentGate(checkpointStore: store)
        let approval = try await gate.prepareResume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], provider: provider)
        let file = try #require(snapshot.files.first { $0.relativePath == "A.swift" })
        try await store.record(.extract(output: "completed elsewhere", relativePath: "A.swift", originalSHA256: file.sha256, provenance: provenance), id: id)
        let backend = RecordingConsentBackend()
        await #expect(throws: (any Error).self) { _ = try await gate.confirm(id: approval.id, backend: backend) }
        #expect(await backend.calls == 0)
    }

    @Test func sourceChangedAfterResumeApprovalBlocksAllTransmission() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.swift", "original A")
        try project.write("B.swift", "original B")
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "fixture")
        let provenance = CandidateProvenance(providerID: provider.id, modelID: provider.modelID, templateVersion: "refactor-v1")
        let store = RefactorCheckpointStore(directory: storage.url)
        let id = try await store.create(snapshot: snapshot, paths: ["A.swift", "B.swift"], provenance: provenance)
        let gate = RefactorConsentGate(checkpointStore: store)
        let approval = try await gate.prepareResume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], provider: provider)
        try project.write("B.swift", "external mutation")
        let backend = RecordingConsentBackend()
        await #expect(throws: (any Error).self) { _ = try await gate.confirm(id: approval.id, backend: backend) }
        #expect(await backend.calls == 0)
    }
    @Test func partialCheckpointRestoresWithoutResendingCompletedFile() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.swift", "original A")
        try project.write("B.swift", "original B")
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "fixture")
        let provenance = CandidateProvenance(providerID: provider.id, modelID: provider.modelID, templateVersion: "refactor-v1")
        let store = RefactorCheckpointStore(directory: storage.url)
        let id = try await store.create(snapshot: snapshot, paths: ["A.swift", "B.swift"], provenance: provenance)
        let file = try #require(snapshot.files.first { $0.relativePath == "A.swift" })
        try await store.record(.extract(output: "completed A", relativePath: "A.swift", originalSHA256: file.sha256, provenance: provenance), id: id)
        let gate = RefactorConsentGate(checkpointStore: store)
        let approval = try await gate.prepareResume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], provider: provider)
        #expect(approval.paths == ["B.swift"])
        let result = try await gate.confirm(id: approval.id, backend: ConsentBackend())
        #expect(result.candidates.map(\.replacement.relativePath) == ["A.swift", "B.swift"])
        #expect(result.candidates[0].replacement.replacement == Data("completed A".utf8))
        let saved = try await store.resume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], provenance: provenance)
        #expect(saved.remainingPaths.isEmpty)
    }
    @Test func resumeRequiresFreshConsentAndSendsOnlyRemainingPaths() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.swift", "original A")
        try project.write("B.swift", "original B")
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "fixture")
        let store = RefactorCheckpointStore(directory: storage.url)
        let gate = RefactorConsentGate(checkpointStore: store)
        let approval = try await gate.prepare(snapshot: snapshot, paths: ["A.swift", "B.swift"], provider: provider, saveCheckpoint: true)
        let result = try await gate.confirm(id: approval.id, backend: ConsentBackend())
        let id = try #require(result.checkpointID)
        let resumed = try await gate.prepareResume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], provider: provider)
        #expect(resumed.paths.isEmpty)
        #expect(resumed.restoredCandidates.count == 2)
        await gate.discard(id: resumed.id)
        await #expect(throws: (any Error).self) { _ = try await gate.confirm(id: resumed.id, backend: ConsentBackend()) }
        let fresh = try await gate.prepareResume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], provider: provider)
        let completed = try await gate.confirm(id: fresh.id, backend: ConsentBackend())
        #expect(completed.candidates.count == 2)
        #expect(completed.checkpointID == id)
    }
    @Test func preparingNewScopeInvalidatesOldApproval() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        try project.write("A.swift", "original")
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "fixture")
        let gate = RefactorConsentGate()
        let first = try await gate.prepare(snapshot: snapshot, paths: ["A.swift"], provider: provider)
        let second = try await gate.prepare(snapshot: snapshot, paths: ["A.swift"], provider: provider)
        await gate.discard(id: first.id)
        await #expect(throws: (any Error).self) { _ = try await gate.confirm(id: first.id, backend: ConsentBackend()) }
        let result = try await gate.confirm(id: second.id, backend: ConsentBackend())
        #expect(result.candidates.count == 1)
    }

    @Test func previewRejectsEnlargedSourceBeforeUnboundedRead() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let file = try project.write("A.swift", "old")
        let change = ChangeSet(projectRoot: project.url, replacements: [.init(relativePath: "A.swift", expectedOriginalSHA256: FileDigest.sha256(Data("old".utf8)), replacement: Data("new".utf8))])
        try Data(repeating: 65, count: 1025).write(to: file)
        let store = ChangeStore(storageDirectory: storage.url)
        await #expect(throws: (any Error).self) { _ = try await store.preview(change, maxFileBytes: 1024) }
    }
    @Test func consentIsExactAndSingleUseWithRecoverableCandidate() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let file = try project.write("A.swift", "struct Original {}\n")
        let original = try Data(contentsOf: file)
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "fixture")
        let gate = RefactorConsentGate()
        let consent = try await gate.prepare(snapshot: snapshot, paths: ["A.swift"], provider: provider)
        #expect(consent.provider == provider)
        #expect(consent.paths == ["A.swift"])
        let result = try await gate.confirm(id: consent.id, backend: ConsentBackend())
        await #expect(throws: (any Error).self) { _ = try await gate.confirm(id: consent.id, backend: ConsentBackend()) }
        #expect(try Data(contentsOf: file) == original)
        let store = ChangeStore(storageDirectory: storage.url)
        let changes = ChangeSet(projectRoot: project.url, replacements: result.candidates.map(\.replacement))
        let previews = try await store.preview(changes)
        #expect(previews.first?.original == original)
        #expect(previews.first?.replacement == Data("struct Changed {}\n".utf8))
        // Explicit test-only application verifies transaction integration; UI stays blocked.
        let transaction = try await store.apply(changes)
        try await store.restore(transactionID: transaction)
        #expect(try Data(contentsOf: file) == original)
    }

    @Test func invalidScopesAndDismissedApprovalsCannotGenerate() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        try project.write("A.swift", "original")
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "fixture")
        let gate = RefactorConsentGate()
        for paths in [[], ["unknown.swift"], ["A.swift", "A.swift"]] {
            await #expect(throws: (any Error).self) { _ = try await gate.prepare(snapshot: snapshot, paths: paths, provider: provider) }
        }
        let consent = try await gate.prepare(snapshot: snapshot, paths: ["A.swift"], provider: provider)
        await gate.discard()
        await #expect(throws: (any Error).self) { _ = try await gate.confirm(id: consent.id, backend: ConsentBackend()) }
    }
}

private actor RecordingConsentBackend: ModelBackend {
    var calls = 0
    func listModels() async throws -> [ModelDescriptor] { [] }
    nonisolated func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self.record()
                continuation.yield(.text("struct Candidate {}"))
                continuation.yield(.finished)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    private func record() { calls += 1 }
}
