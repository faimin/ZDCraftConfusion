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
