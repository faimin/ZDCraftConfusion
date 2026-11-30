import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct RefactorProtectionPanelTests {
    @Test func protectedIdentifiersReachEveryGateAndEditingInvalidatesApprovals() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("func keepMe() {}\n".utf8).write(to: root.appendingPathComponent("A.swift"))
        let snapshot = try await ProjectScanner().scan(root: root)
        let provider = ProviderConfiguration(name: "fixture", kind: .openAI, baseURL: URL(string: "https://example.invalid/v1")!, modelID: "fixture")
        let model = RefactorPanelModel(changeStore: ChangeStore(storageDirectory: root.appendingPathComponent("backups")),
            checkpointStore: RefactorCheckpointStore(directory: root.appendingPathComponent("checkpoints")))
        model.providers = [provider]
        model.providerID = provider.id
        model.paths = ["A.swift"]

        model.protectedSymbolsText = "keepMe, other"
        await model.prepare(snapshot)
        #expect(model.consent?.protection.symbols == ["keepMe", "other"])
        model.protectedSymbolsText = "keepMe"
        #expect(model.consent == nil)

        model.providerWeights = [provider.id: 1]
        await model.prepareWeighted(snapshot)
        #expect(model.weightedConsent?.protection.symbols == ["keepMe"])
        model.protectedSymbolsText = ""
        #expect(model.weightedConsent == nil)

        model.protectedSymbolsText = "not-an-identifier"
        await model.prepare(snapshot)
        await model.prepareWeighted(snapshot)
        #expect(model.consent == nil && model.weightedConsent == nil)
        #expect(model.status.contains("受保护标识符"))
        #expect(!model.busy && model.candidates.isEmpty)
    }

    @Test func dynamicSurfaceToggleIsForwardedAndRevokesApproval() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("@objc func keepMe() {}\n".utf8).write(to: root.appendingPathComponent("A.swift"))
        let snapshot = try await ProjectScanner().scan(root: root)
        let provider = ProviderConfiguration(name: "fixture", kind: .openAI, baseURL: URL(string: "https://example.invalid/v1")!, modelID: "fixture")
        let model = RefactorPanelModel(changeStore: ChangeStore(storageDirectory: root.appendingPathComponent("backups")),
            checkpointStore: RefactorCheckpointStore(directory: root.appendingPathComponent("checkpoints")))
        model.providers = [provider]
        model.providerID = provider.id
        model.paths = ["A.swift"]
        model.detectsDynamicSurfaces = true
        await model.prepare(snapshot)
        #expect(model.consent?.protection.detectsDynamicSurfaces == true)
        #expect(model.consent?.protection.symbols.isEmpty == true)
        model.detectsDynamicSurfaces = false
        #expect(model.consent == nil)
        model.providerWeights = [provider.id: 1]
        model.detectsDynamicSurfaces = true
        await model.prepareWeighted(snapshot)
        #expect(model.weightedConsent?.protection.detectsDynamicSurfaces == true)
        model.detectsDynamicSurfaces = false
        #expect(model.weightedConsent == nil)
    }

    @Test func chunkBudgetIsForwardedValidatedAndRevokesApproval() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("func keepMe() {}\n".utf8).write(to: root.appendingPathComponent("A.swift"))
        let snapshot = try await ProjectScanner().scan(root: root)
        let provider = ProviderConfiguration(name: "fixture", kind: .openAI, baseURL: URL(string: "https://example.invalid/v1")!, modelID: "fixture")
        let model = RefactorPanelModel(changeStore: ChangeStore(storageDirectory: root.appendingPathComponent("backups")),
            checkpointStore: RefactorCheckpointStore(directory: root.appendingPathComponent("checkpoints")))
        model.providers = [provider]
        model.providerID = provider.id
        model.paths = ["A.swift"]
        model.chunkBudgetText = "4096"
        await model.prepare(snapshot)
        #expect(model.consent?.chunking.maxChunkBytes == 4096)
        model.chunkBudgetText = "8192"
        #expect(model.consent == nil)
        model.providerWeights = [provider.id: 1]
        await model.prepareWeighted(snapshot)
        #expect(model.weightedConsent?.chunking.maxChunkBytes == 8192)
        model.chunkBudgetText = ""
        #expect(model.weightedConsent == nil)
        await model.prepare(snapshot)
        #expect(model.consent?.chunking == RefactorChunking.none)
        model.chunkBudgetText = "12"
        await model.prepare(snapshot)
        #expect(model.consent == nil)
        #expect(model.status.contains("分块上限"))
        #expect(!model.busy && model.candidates.isEmpty)
    }
}
