import Foundation
import Testing
@testable import ConfutionCore

struct BatchCandidateApplicationTests {
    private func candidate(_ path: String, _ original: String, _ replacement: String) throws -> RefactorCandidate {
        try .extract(output: replacement, relativePath: path, originalSHA256: FileDigest.sha256(Data(original.utf8)),
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
    }

    private func validations(_ items: [RefactorCandidate]) -> [String: SyntaxValidationResult] {
        Dictionary(uniqueKeysWithValues: items.map { ($0.replacement.relativePath,
            .init(replacementSHA256: FileDigest.sha256($0.replacement.replacement), status: .passed,
                  language: $0.replacement.relativePath.hasSuffix(".dart") ? .dart : .swift)) })
    }

    @Test func mixedBatchIsExplicitSingleUseAndRestoresExactBytes() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let a = try project.write("A.swift", "struct A {}\n")
        let b = try project.write("b.dart", "void main() {}\n")
        let items = try [candidate("A.swift", "struct A {}\n", "struct B {}\n"),
                         candidate("b.dart", "void main() {}\n", "void main() { print(42); }\n")]
        let store = ChangeStore(storageDirectory: storage.url), gate = CandidateApplication(store: store)
        let approval = try await gate.prepareBatch(root: project.url, candidates: items, validations: validations(items))
        #expect(approval.previews.map(\.relativePath) == ["A.swift", "b.dart"])
        #expect(try Data(contentsOf: a) == approval.previews[0].original)
        let id = try await gate.confirmBatch(id: approval.id)
        #expect(try Data(contentsOf: a) == items[0].replacement.replacement)
        #expect(try Data(contentsOf: b) == items[1].replacement.replacement)
        await #expect(throws: (any Error).self) { try await gate.confirmBatch(id: approval.id) }
        try await store.restore(transactionID: id)
        #expect(try Data(contentsOf: a) == approval.previews[0].original)
        #expect(try Data(contentsOf: b) == approval.previews[1].original)
    }

    @Test func invalidBatchesInvalidateOldApprovalWithoutWrites() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let a = try project.write("A.swift", "struct A {}\n")
        let item = try candidate("A.swift", "struct A {}\n", "struct B {}\n")
        let gate = CandidateApplication(store: ChangeStore(storageDirectory: storage.url))
        let old = try await gate.prepareBatch(root: project.url, candidates: [item], validations: validations([item]))
        for items in [[], [item, item], Array(repeating: item, count: 201)] {
            await #expect(throws: (any Error).self) {
                try await gate.prepareBatch(root: project.url, candidates: items, validations: [:])
            }
        }
        for duplicatePath in ["A.swift", "a.swift"] {
            let duplicate = try candidate(duplicatePath, "struct A {}\n", "struct B {}\n")
            var results = validations([item])
            results[duplicatePath] = .init(replacementSHA256: FileDigest.sha256(duplicate.replacement.replacement), status: .passed)
            await #expect(throws: (any Error).self) {
                try await gate.prepareBatch(root: project.url, candidates: [duplicate, item], validations: results)
            }
        }
        await #expect(throws: (any Error).self) { try await gate.confirmBatch(id: old.id) }
        for result in [SyntaxValidationResult(replacementSHA256: "wrong", status: .passed),
                       .init(replacementSHA256: FileDigest.sha256(item.replacement.replacement), status: .failed),
                       .init(replacementSHA256: FileDigest.sha256(item.replacement.replacement), status: .passed, language: .dart)] {
            await #expect(throws: (any Error).self) {
                try await gate.prepareBatch(root: project.url, candidates: [item], validations: ["A.swift": result])
            }
        }
        #expect(try Data(contentsOf: a) == Data("struct A {}\n".utf8))
    }

    @Test func externalEditPreflightsWholeBatchAndInterruptedCommitRecovers() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let a = try project.write("A.swift", "struct A {}\n")
        let b = try project.write("B.swift", "struct B {}\n")
        let items = try [candidate("A.swift", "struct A {}\n", "struct C {}\n"),
                         candidate("B.swift", "struct B {}\n", "struct D {}\n")]
        let store = ChangeStore(storageDirectory: storage.url, beforeCommit: { index in
            if index == 1 { throw ChangeError.invalidJournal }
        })
        let gate = CandidateApplication(store: store)
        let stale = try await gate.prepareBatch(root: project.url, candidates: items, validations: validations(items))
        try Data("external".utf8).write(to: b)
        await #expect(throws: (any Error).self) { try await gate.confirmBatch(id: stale.id) }
        #expect(try Data(contentsOf: a) == Data("struct A {}\n".utf8))
        #expect(try await store.pendingTransactions().isEmpty)
        try Data("struct B {}\n".utf8).write(to: b)
        let approval = try await gate.prepareBatch(root: project.url, candidates: items, validations: validations(items))
        await #expect(throws: (any Error).self) { try await gate.confirmBatch(id: approval.id) }
        let reopened = ChangeStore(storageDirectory: storage.url)
        let ids = try await reopened.pendingTransactions()
        #expect(ids.count == 1)
        try await reopened.restore(transactionID: #require(ids.first))
        #expect(try Data(contentsOf: a) == Data("struct A {}\n".utf8))
        #expect(try Data(contentsOf: b) == Data("struct B {}\n".utf8))
    }
}
