import Foundation
import Testing
@testable import ConfutionCore

struct CandidateApplicationTests {
    @Test func dartApplicationRequiresDartBoundValidationAndRestores() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let original = Data("void main() { print(1); }\n".utf8)
        let file = project.url.appendingPathComponent("main.dart")
        try original.write(to: file)
        let item = try RefactorCandidate.extract(output: "void main() { print(2); }\n", relativePath: "main.dart", originalSHA256: FileDigest.sha256(original),
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        let store = ChangeStore(storageDirectory: storage.url)
        let gate = CandidateApplication(store: store)
        let hash = FileDigest.sha256(item.replacement.replacement)
        await #expect(throws: ProviderError.self) {
            try await gate.prepare(root: project.url, candidate: item, validation: .init(replacementSHA256: hash, status: .passed))
        }
        let approval = try await gate.prepare(root: project.url, candidate: item,
            validation: .init(replacementSHA256: hash, status: .passed, language: .dart))
        let transaction = try await gate.confirm(id: approval.id)
        #expect(try Data(contentsOf: file) == item.replacement.replacement)
        try await store.restore(transactionID: transaction)
        #expect(try Data(contentsOf: file) == original)
    }
    @Test func replacedRootCannotRedirectApprovedWrite() async throws {
        let directory = try TestDirectory(), other = try TestDirectory(), storage = try TestDirectory()
        defer { directory.remove(); other.remove(); storage.remove() }
        let root = directory.url.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("struct Original {}\n".utf8).write(to: root.appendingPathComponent("A.swift"))
        let outside = try other.write("A.swift", "struct Original {}\n")
        let application = CandidateApplication(store: ChangeStore(storageDirectory: storage.url))
        let item = try candidate()
        let approval = try await application.prepare(root: root, candidate: item,
            validation: .init(replacementSHA256: FileDigest.sha256(item.replacement.replacement), status: .passed))
        let moved = directory.url.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: root, to: moved)
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: other.url)
        await #expect(throws: (any Error).self) { _ = try await application.confirm(id: approval.id) }
        #expect(try Data(contentsOf: outside) == Data("struct Original {}\n".utf8))
        #expect(try Data(contentsOf: moved.appendingPathComponent("A.swift")) == Data("struct Original {}\n".utf8))
    }
    private func candidate() throws -> RefactorCandidate {
        try .extract(output: "struct Changed {}\n", relativePath: "A.swift", originalSHA256: FileDigest.sha256(Data("struct Original {}\n".utf8)),
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
    }

    @Test func requiresMatchingPassedSyntaxBeforePreparing() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.swift", "struct Original {}\n")
        let application = CandidateApplication(store: ChangeStore(storageDirectory: storage.url))
        let item = try candidate()
        for result: SyntaxValidationResult? in [nil, .init(replacementSHA256: "wrong", status: .passed),
            .init(replacementSHA256: FileDigest.sha256(item.replacement.replacement), status: .failed)] {
            await #expect(throws: (any Error).self) { _ = try await application.prepare(root: project.url, candidate: item, validation: result) }
        }
    }

    @Test func explicitConfirmationAppliesOnceAndRestoresOriginal() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let file = try project.write("A.swift", "struct Original {}\n")
        let store = ChangeStore(storageDirectory: storage.url)
        let application = CandidateApplication(store: store)
        let item = try candidate()
        let approval = try await application.prepare(root: project.url, candidate: item,
            validation: .init(replacementSHA256: FileDigest.sha256(item.replacement.replacement), status: .passed))
        #expect(approval.preview.original == Data("struct Original {}\n".utf8))
        #expect(try Data(contentsOf: file) == approval.preview.original)
        let transaction = try await application.confirm(id: approval.id)
        #expect(try Data(contentsOf: file) == item.replacement.replacement)
        await #expect(throws: (any Error).self) { _ = try await application.confirm(id: approval.id) }
        try await store.restore(transactionID: transaction)
        #expect(try Data(contentsOf: file) == approval.preview.original)
    }

    @Test func dismissalAndExternalEditsBlockApply() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let file = try project.write("A.swift", "struct Original {}\n")
        let application = CandidateApplication(store: ChangeStore(storageDirectory: storage.url))
        let item = try candidate()
        let validation = SyntaxValidationResult(replacementSHA256: FileDigest.sha256(item.replacement.replacement), status: .passed)
        let dismissed = try await application.prepare(root: project.url, candidate: item, validation: validation)
        await application.discard(id: dismissed.id)
        await #expect(throws: (any Error).self) { _ = try await application.confirm(id: dismissed.id) }
        let approval = try await application.prepare(root: project.url, candidate: item, validation: validation)
        try Data("external edit".utf8).write(to: file)
        await #expect(throws: (any Error).self) { _ = try await application.confirm(id: approval.id) }
        #expect(try Data(contentsOf: file) == Data("external edit".utf8))
    }

    @Test func simultaneousConfirmationsCreateOnlyOneTransaction() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.swift", "struct Original {}\n")
        let store = ChangeStore(storageDirectory: storage.url)
        let application = CandidateApplication(store: store)
        let item = try candidate()
        let approval = try await application.prepare(root: project.url, candidate: item,
            validation: .init(replacementSHA256: FileDigest.sha256(item.replacement.replacement), status: .passed))
        let successes = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<2 {
                group.addTask {
                    do { _ = try await application.confirm(id: approval.id); return true }
                    catch { return false }
                }
            }
            var count = 0
            for await success in group where success { count += 1 }
            return count
        }
        #expect(successes == 1)
        #expect(try await store.pendingTransactions().count == 1)
    }
}
