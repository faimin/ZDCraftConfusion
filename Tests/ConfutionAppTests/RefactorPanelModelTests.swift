import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct RefactorPanelModelTests {
    @Test func syntaxValidationStoresOnlyMatchingCandidateResult() async throws {
        let candidate = try RefactorCandidate.extract(output: "struct Valid {}", relativePath: "A.swift", originalSHA256: "hash",
            provenance: .init(providerID: UUID(), modelID: "m", templateVersion: "v1"))
        let model = RefactorPanelModel()
        model.candidates = [candidate]
        await model.validateSyntax(candidate)
        #expect(model.syntaxResults["A.swift"]?.status == .passed)
        #expect(model.syntaxResults["A.swift"]?.replacementSHA256 == FileDigest.sha256(candidate.replacement.replacement))
        model.reset()
        #expect(model.syntaxResults.isEmpty)
    }
    @Test func resetDiscardsSuspendedPreparation() async throws {
        let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost/v1")!, modelID: "m")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("A.swift")
        try Data("original".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: root) }
        let snapshot = try await ProjectScanner().scan(root: root, options: .init())
        let gate = RefactorConsentGate()
        var waiting: CheckedContinuation<Void, Never>?
        var started: CheckedContinuation<Void, Never>?
        let model = RefactorPanelModel(prepareApproval: { snapshot, paths, provider in
            await withCheckedContinuation { continuation in
                waiting = continuation
                started?.resume()
            }
            return try await gate.prepare(snapshot: snapshot, paths: paths, provider: provider)
        })
        model.providers = [provider]; model.providerID = provider.id
        model.paths = ["A.swift"]
        let task = Task { await model.prepare(snapshot) }
        await withCheckedContinuation { started = $0 }
        model.reset()
        let resetStatus = model.status
        waiting?.resume()
        await task.value
        #expect(model.consent == nil)
        #expect(model.status == resetStatus)
    }

    @Test func stalePreviewFailureCannotOverrideResetState() async throws {
        var waiting: CheckedContinuation<[ChangePreview], Error>?
        var started: CheckedContinuation<Void, Never>?
        let model = RefactorPanelModel(loadPreview: { _, _ in
            try await withCheckedThrowingContinuation { continuation in
                waiting = continuation
                started?.resume()
            }
        })
        let candidate = try RefactorCandidate.extract(output: "new", relativePath: "A.swift", originalSHA256: "hash",
            provenance: .init(providerID: UUID(), modelID: "m", templateVersion: "v1"))
        let task = Task { await model.show(candidate, root: URL(fileURLWithPath: "/synthetic")) }
        await withCheckedContinuation { started = $0 }
        model.reset()
        let resetStatus = model.status
        waiting?.resume(throwing: ProviderError.invalidResponse)
        await task.value
        #expect(model.status == resetStatus)
        #expect(model.preview == nil)
    }
}
