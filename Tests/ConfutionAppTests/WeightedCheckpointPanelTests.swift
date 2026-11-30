import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

private actor EchoBackend: ModelBackend {
    func listModels() -> [ModelDescriptor] { [] }
    nonisolated func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.text(request.input.contains("fail") ? "" : request.input + "// done\n"))
            continuation.yield(.finished)
            continuation.finish()
        }
    }
}

@MainActor struct WeightedCheckpointPanelTests {
    @Test func weightedPreparationSavesAndResumesPerDestinationCheckpoints() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["A", "B", "C", "D"] {
            try Data("func \(name.lowercased())() {}\n\(name == "B" ? "// fail\n" : "")".utf8).write(to: root.appendingPathComponent("\(name).swift"))
        }
        let snapshot = try await ProjectScanner().scan(root: root)
        let first = ProviderConfiguration(name: "first", kind: .openAI, baseURL: URL(string: "https://example.invalid/v1")!, modelID: "first")
        let second = ProviderConfiguration(name: "second", kind: .openAI, baseURL: URL(string: "https://example.invalid/v2")!, modelID: "second")
        let store = RefactorCheckpointStore(directory: root.appendingPathComponent("checkpoints"))
        let model = RefactorPanelModel(changeStore: ChangeStore(storageDirectory: root.appendingPathComponent("backups")), checkpointStore: store)
        model.providers = [first, second]
        model.providerWeights = [first.id: 1, second.id: 1]
        model.paths = ["A.swift", "B.swift", "C.swift", "D.swift"]
        model.saveCheckpoint = true
        await model.prepareWeighted(snapshot)
        #expect(model.weightedConsent?.saveCheckpoint == true)
        model.discardWeighted()

        // Same store, independently produced weighted checkpoints (no network).
        let gate = WeightedRefactorConsentGate(checkpointStore: store)
        let approval = try await gate.prepare(snapshot: snapshot, paths: model.paths.sorted(),
            providers: [.init(provider: first, weight: 1), .init(provider: second, weight: 1)], saveCheckpoint: true)
        let result = try await gate.confirm(id: approval.id, backends: [first.id: EchoBackend(), second.id: EchoBackend()])
        #expect(result.checkpointIDs.count == 2)

        model.resumeCheckpointText = result.checkpointIDs.map(\.uuidString).joined(separator: ", ")
        await model.prepareWeighted(snapshot)
        let resumed = try #require(model.weightedConsent)
        #expect(Set(resumed.checkpointIDs.values) == Set(result.checkpointIDs))
        #expect(resumed.assignments.flatMap(\.paths) == ["B.swift"])
        #expect(resumed.restoredCandidates.count == 3)
        model.discardWeighted()

        model.resumeCheckpointText = "not-a-uuid"
        await model.prepareWeighted(snapshot)
        #expect(model.weightedConsent == nil)
        #expect(model.status.contains("检查点"))
        #expect(!model.busy)
    }
}
