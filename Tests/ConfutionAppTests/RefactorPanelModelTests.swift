import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@Suite(.serialized) @MainActor struct RefactorPanelModelTests {
    @Test func checkpointBrowserPagesTwentyRecordsAndClearsInvalidPage() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = directory.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Data("struct A {}".utf8).write(to: project.appendingPathComponent("A.swift"))
        let snapshot = try await ProjectScanner().scan(root: project, options: .init())
        let store = RefactorCheckpointStore(directory: directory.appendingPathComponent("checkpoints"))
        for _ in 0..<21 {
            _ = try await store.create(snapshot: snapshot, paths: ["A.swift"], provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        }
        let model = RefactorPanelModel(checkpointStore: store)
        await model.refreshCheckpoints()
        let first = Set(model.checkpointList.map(\.id))
        #expect(first.count == 20)
        await model.refreshCheckpoints(page: 1)
        #expect(model.checkpointList.count == 1)
        #expect(first.isDisjoint(with: Set(model.checkpointList.map(\.id))))
        #expect(model.checkpointPage == 1)
        await model.refreshCheckpoints(page: -1)
        #expect(model.checkpointList.isEmpty)
        #expect(!model.loadingCheckpoints)
    }
    @Test func refreshCheckpointsBuildsSanitizedProgressList() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = directory.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Data("struct A {}".utf8).write(to: project.appendingPathComponent("A.swift"))
        let snapshot = try await ProjectScanner().scan(root: project, options: .init())
        let provenance = CandidateProvenance(providerID: UUID(), modelID: "fixture", templateVersion: "v1")
        let store = RefactorCheckpointStore(directory: directory.appendingPathComponent("checkpoints"))
        let id = try await store.create(snapshot: snapshot, paths: ["A.swift"], provenance: provenance)
        let model = RefactorPanelModel(checkpointStore: store)
        await model.refreshCheckpoints()
        #expect(model.checkpointList.map(\.id) == [id])
        #expect(model.checkpointList.first?.projectLabel == "project")
        #expect(model.checkpointList.first?.completedCount == 0)
        #expect(model.checkpointList.first?.totalCount == 1)
        #expect(!String(describing: model.checkpointList).contains(directory.path))
        try Data("broken".utf8).write(to: directory.appendingPathComponent("checkpoints/\(UUID()).json"))
        await model.refreshCheckpoints()
        #expect(model.checkpointList.count == 1)
        #expect(model.checkpointListStatus.contains("不可读取 1"))
        let candidate = try RefactorCandidate.extract(output: "struct B {}", relativePath: "A.swift",
            originalSHA256: snapshot.files[0].sha256, provenance: provenance)
        model.candidates = [candidate]
        model.syntaxResults["A.swift"] = .init(replacementSHA256: FileDigest.sha256(candidate.replacement.replacement), status: .passed)
        let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio,
            baseURL: URL(string: "http://localhost/v1")!, modelID: "fixture")
        model.consent = try await RefactorConsentGate().prepare(snapshot: snapshot, paths: ["A.swift"], provider: provider)
        #expect(model.consent != nil)
        await model.selectCheckpoint(id)
        #expect(model.resumeCheckpointText == id.uuidString)
        #expect(model.checkpointSummary?.id == id)
        #expect(model.consent == nil)
        #expect(model.localConsent == nil)
        #expect(model.candidates.isEmpty)
        #expect(model.syntaxResults.isEmpty)
        await model.selectCheckpoint(UUID())
        #expect(model.resumeCheckpointText == id.uuidString)
    }
    @Test func scopeValidationIsSeparateEvidenceAndResetClearsIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("struct A {}\n".utf8).write(to: root.appendingPathComponent("A.swift"))
        let snapshot = try await ProjectScanner().scan(root: root, options: .init())
        let candidate = try RefactorCandidate.extract(output: "import Foundation\nstruct B {}\n", relativePath: "A.swift",
            originalSHA256: snapshot.files[0].sha256, provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        let model = RefactorPanelModel()
        await model.validateSwiftScope(snapshot)
        #expect(model.scopeValidation == nil)
        model.candidates = [candidate]
        await model.validateSwiftScope(snapshot)
        #expect(model.scopeValidation?.status == .unsupported)
        #expect(model.scopeValidation?.files.count == 1)
        #expect(model.syntaxResults.isEmpty)
        #expect(model.batchApplicationApproval == nil)
        model.syntaxResults["A.swift"] = .init(replacementSHA256: FileDigest.sha256(candidate.replacement.replacement), status: .passed)
        await model.prepareBatchApplication(root: root)
        let approval = try #require(model.batchApplicationApproval)
        try Data("external".utf8).write(to: root.appendingPathComponent("A.swift"))
        await model.confirmBatchApplication(approval, acknowledgesRisk: true)
        #expect(model.lastAppliedTransaction == nil)
        #expect(model.scopeValidation == nil)
        model.reset()
        #expect(model.scopeValidation == nil)
    }
    @Test func batchApplicationRequiresAcknowledgementAndResetInvalidatesReview() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ChangeStore(storageDirectory: root.appendingPathComponent("backups"))
        let model = RefactorPanelModel(changeStore: store)
        var items: [RefactorCandidate] = []
        for name in ["A", "B"] {
            let original = "struct \(name) {}\n"
            try Data(original.utf8).write(to: root.appendingPathComponent("\(name).swift"))
            let item = try RefactorCandidate.extract(output: original + "// reviewed\n", relativePath: "\(name).swift",
                originalSHA256: FileDigest.sha256(Data(original.utf8)),
                provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
            items.append(item)
            model.syntaxResults[item.replacement.relativePath] = .init(replacementSHA256: FileDigest.sha256(item.replacement.replacement), status: .passed)
        }
        model.candidates = items
        await model.prepareBatchApplication(root: root)
        let dismissed = try #require(model.batchApplicationApproval)
        model.reset()
        await model.confirmBatchApplication(dismissed, acknowledgesRisk: true)
        #expect(model.lastAppliedTransaction == nil)
        model.candidates = items
        for item in items {
            model.syntaxResults[item.replacement.relativePath] = .init(replacementSHA256: FileDigest.sha256(item.replacement.replacement), status: .passed)
        }
        await model.prepareBatchApplication(root: root)
        let approval = try #require(model.batchApplicationApproval)
        await model.confirmBatchApplication(approval, acknowledgesRisk: false)
        #expect(model.lastAppliedTransaction == nil)
        await model.confirmBatchApplication(approval, acknowledgesRisk: true)
        let id = try #require(model.lastAppliedTransaction)
        #expect(model.candidates.isEmpty)
        for item in items { #expect(try Data(contentsOf: root.appendingPathComponent(item.replacement.relativePath)) == item.replacement.replacement) }
        try await store.restore(transactionID: id)
        for preview in approval.previews { #expect(try Data(contentsOf: root.appendingPathComponent(preview.relativePath)) == preview.original) }
    }
    @Test func dartAnalysisIsSeparateAndResetClearsResult() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let runtime = directory.appendingPathComponent("dart")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: runtime)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: runtime.path)
        let model = RefactorPanelModel()
        model.dartExecutablePath = runtime.path
        let candidate = try RefactorCandidate.extract(output: "void main() {}", relativePath: "main.dart", originalSHA256: "fixture",
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        await model.analyzeDart(candidate)
        #expect(model.dartAnalysisResults.isEmpty)
        model.candidates = [candidate]
        await model.analyzeDart(candidate)
        #expect(model.dartAnalysisResults["main.dart"]?.status == .passed)
        #expect(model.syntaxResults.isEmpty)
        #expect(model.applicationApproval == nil)
        model.reset()
        #expect(model.dartAnalysisResults.isEmpty)
    }
    @Test func dartApplicationUsesLanguageBoundPassAndRechecksProjectContext() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("main.dart")
        let marker = root.appendingPathComponent("context")
        try Data("original".utf8).write(to: marker)
        try Data("void main() {}".utf8).write(to: source)
        let store = ChangeStore(storageDirectory: root.appendingPathComponent("backups"))
        let model = RefactorPanelModel(sourceContextCheck: {
            guard try Data(contentsOf: marker) == Data("original".utf8) else { throw FlutterProjectError.invalidManifest }
        }, changeStore: store)
        let item = try RefactorCandidate.extract(output: "void main() { print(1); }", relativePath: "main.dart",
            originalSHA256: FileDigest.sha256(Data("void main() {}".utf8)),
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        model.candidates = [item]
        model.syntaxResults["main.dart"] = .init(replacementSHA256: FileDigest.sha256(item.replacement.replacement), status: .passed, language: .dart)
        await model.show(item, root: root)
        await model.prepareApplication(root: root)
        let approval = try #require(model.applicationApproval)
        try Data("changed".utf8).write(to: marker)
        await model.confirmApplication(approval, acknowledgesRisk: true)
        #expect(model.lastAppliedTransaction == nil)
        #expect(try String(contentsOf: source, encoding: .utf8) == "void main() {}")
        try Data("original".utf8).write(to: marker)
        await model.prepareApplication(root: root)
        await model.confirmApplication(try #require(model.applicationApproval), acknowledgesRisk: true)
        let id = try #require(model.lastAppliedTransaction)
        #expect(try Data(contentsOf: source) == item.replacement.replacement)
        try await store.restore(transactionID: id)
        #expect(try String(contentsOf: source, encoding: .utf8) == "void main() {}")
    }
    @Test func typecheckCannotValidateUnlistedCandidateAndResetClearsResults() async throws {
        let model = RefactorPanelModel()
        let item = try RefactorCandidate.extract(output: "struct A {}", relativePath: "A.swift", originalSHA256: "original",
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        await model.validateTypes(item)
        #expect(model.typecheckResults.isEmpty)
        model.candidates = [item]
        await model.validateTypes(item)
        #expect(model.typecheckResults["A.swift"]?.status == .passed)
        #expect(model.syntaxResults.isEmpty)
        #expect(model.applicationApproval == nil)
        model.reset()
        #expect(model.typecheckResults.isEmpty)
    }
    @Test func checkpointDeletionRequiresReviewedApprovalAndDoesNotClearCandidates() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("original".utf8).write(to: root.appendingPathComponent("A.swift"))
        let snapshot = try await ProjectScanner().scan(root: root, options: .init())
        let store = RefactorCheckpointStore(directory: root.appendingPathComponent("state"))
        let provenance = CandidateProvenance(providerID: UUID(), modelID: "fixture", templateVersion: "v1")
        let id = try await store.create(snapshot: snapshot, paths: ["A.swift"], provenance: provenance)
        let model = RefactorPanelModel(checkpointStore: store)
        model.resumeCheckpointText = id.uuidString
        await model.inspectCheckpoint()
        let summary = try #require(model.checkpointSummary)
        await model.confirmCheckpointDeletion(summary)
        #expect(try await store.identifiers() == [id])
        model.prepareCheckpointDeletion()
        #expect(model.checkpointDeletion?.id == id)
        model.cancelCheckpointDeletion()
        await model.confirmCheckpointDeletion(summary)
        #expect(try await store.identifiers() == [id])
        let candidate = try RefactorCandidate.extract(output: "candidate", relativePath: "A.swift", originalSHA256: snapshot.files[0].sha256, provenance: provenance)
        model.candidates = [candidate]
        model.prepareCheckpointDeletion()
        await model.confirmCheckpointDeletion(summary)
        #expect(try await store.identifiers().isEmpty)
        #expect(model.candidates.count == 1)
        #expect(model.resumeCheckpointText.isEmpty)
        #expect(model.checkpointDeletion == nil)
    }
    @Test func checkpointDetailsDoNotRestoreCandidatesOrApproveTransmission() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("struct A {}".utf8).write(to: root.appendingPathComponent("A.swift"))
        let snapshot = try await ProjectScanner().scan(root: root, options: .init())
        let store = RefactorCheckpointStore(directory: root.appendingPathComponent("state"))
        let id = try await store.create(snapshot: snapshot, paths: ["A.swift"], provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "refactor-v1"))
        let model = RefactorPanelModel(checkpointStore: store)
        model.resumeCheckpointText = id.uuidString
        await model.inspectCheckpoint()
        #expect(model.checkpointSummary?.id == id)
        #expect(model.consent == nil)
        #expect(model.candidates.isEmpty)
        model.reset()
        #expect(model.checkpointSummary == nil)
    }
    @Test func applicationRequiresReviewedPreviewAndAcknowledgement() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("A.swift")
        let original = Data("struct Original {}".utf8)
        try original.write(to: file)
        let store = ChangeStore(storageDirectory: root.appendingPathComponent("transactions"))
        let model = RefactorPanelModel(changeStore: store)
        let candidate = try RefactorCandidate.extract(output: "struct Changed {}", relativePath: "A.swift", originalSHA256: FileDigest.sha256(original),
            provenance: .init(providerID: UUID(), modelID: "m", templateVersion: "v1"))
        model.candidates = [candidate]
        await model.prepareApplication(root: root)
        #expect(model.applicationApproval == nil)
        await model.show(candidate, root: root)
        await model.validateSyntax(candidate)
        await model.prepareApplication(root: root)
        let approval = try #require(model.applicationApproval)
        await model.confirmApplication(approval, acknowledgesRisk: false)
        #expect(try Data(contentsOf: file) == original)
        await model.confirmApplication(approval, acknowledgesRisk: true)
        #expect(try Data(contentsOf: file) == candidate.replacement.replacement)
        #expect(model.applicationApproval == nil)
        #expect(model.lastAppliedTransaction != nil)
    }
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
