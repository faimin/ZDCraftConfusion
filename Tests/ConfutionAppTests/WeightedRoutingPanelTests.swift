import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct WeightedRoutingPanelTests {
    @Test func preparesExactDestinationsWithoutSendingAndResetDiscardsConsent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("struct A {}".utf8).write(to: root.appendingPathComponent("A.swift"))
        let snapshot = try await ProjectScanner().scan(root: root)
        let provider = ProviderConfiguration(name: "fixture", kind: .openAI, baseURL: URL(string: "https://example.invalid/v1")!, modelID: "fixture")
        let model = RefactorPanelModel(changeStore: ChangeStore(storageDirectory: root.appendingPathComponent("backups")))
        model.providers = [provider]
        model.providerWeights = [provider.id: 2]
        model.paths = ["A.swift"]
        await model.prepareWeighted(snapshot)
        #expect(model.weightedConsent?.assignments.first?.paths == ["A.swift"])
        #expect(!model.busy && model.candidates.isEmpty)
        model.reset()
        #expect(model.weightedConsent == nil)
    }
}
