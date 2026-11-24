import Foundation
import Testing
@testable import ConfutionCore

struct VersionSwitchTests {
    @Test func separatelyAuthorizedWrongRootIsRejectedBeforeReview() async throws {
        let project = try TestDirectory(), storage = try TestDirectory(), other = try TestDirectory()
        defer { project.remove(); storage.remove(); other.remove() }
        try project.write("A.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(changeSet(root: project.url))
        try await store.restore(transactionID: id)
        let gate = VersionSwitchGate(store: store)
        await #expect(throws: (any Error).self) {
            try await gate.prepare(transactionID: id, authorizedRoot: other.url)
        }
        let approval = try await gate.prepare(transactionID: id, authorizedRoot: project.url)
        #expect(approval.root.standardizedFileURL.path == project.url.standardizedFileURL.path)
    }
    @Test func unrelatedStorageEntriesDoNotHideRestoredCandidateHistory() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(changeSet(root: project.url))
        try await store.restore(transactionID: id)
        for index in 0..<1001 { try storage.write("unrelated-\(index)", "keep") }
        #expect(try await store.restoredTransactions().contains(id))
        #expect(try await store.restoredTransactions(after: id).isEmpty)
    }
    @Test func rootSubstitutionAndDiscardedApprovalNeverWrite() async throws {
        let parent = try TestDirectory(), storage = try TestDirectory()
        defer { parent.remove(); storage.remove() }
        let root = parent.url.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("original".utf8).write(to: root.appendingPathComponent("A.swift"))
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(changeSet(root: root))
        try await store.restore(transactionID: id)
        let gate = VersionSwitchGate(store: store)
        let old = try await gate.prepare(transactionID: id)
        await gate.discard(id: old.id)
        await #expect(throws: (any Error).self) { try await gate.confirm(id: old.id) }
        let approval = try await gate.prepare(transactionID: id)
        try FileManager.default.moveItem(at: root, to: parent.url.appendingPathComponent("moved"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let replacement = root.appendingPathComponent("A.swift")
        try Data("original".utf8).write(to: replacement)
        await #expect(throws: (any Error).self) { try await gate.confirm(id: approval.id) }
        #expect(try Data(contentsOf: replacement) == Data("original".utf8))
    }
    @Test func restoredCandidateCanBeReviewedReappliedAndRestoredExactly() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let source = try project.write("A.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(changeSet(root: project.url))
        try await store.restore(transactionID: id)
        let gate = VersionSwitchGate(store: store)
        let approval = try await gate.prepare(transactionID: id)
        #expect(approval.previews.first?.original == Data("original".utf8))
        #expect(approval.previews.first?.replacement == Data("changed".utf8))
        #expect(try Data(contentsOf: source) == Data("original".utf8))
        let reapplied = try await gate.confirm(id: approval.id)
        #expect(reapplied != id)
        #expect(try Data(contentsOf: source) == Data("changed".utf8))
        await #expect(throws: (any Error).self) { try await gate.confirm(id: approval.id) }
        try await store.restore(transactionID: reapplied)
        #expect(try Data(contentsOf: source) == Data("original".utf8))
    }

    @Test func changedSourceAndCorruptCandidateBlockReapply() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let source = try project.write("A.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(changeSet(root: project.url))
        let gate = VersionSwitchGate(store: store)
        await #expect(throws: (any Error).self) { try await gate.prepare(transactionID: id) }
        try await store.restore(transactionID: id)
        let approval = try await gate.prepare(transactionID: id)
        try Data("external".utf8).write(to: source)
        await #expect(throws: (any Error).self) { try await gate.confirm(id: approval.id) }
        #expect(try Data(contentsOf: source) == Data("external".utf8))
        try Data("original".utf8).write(to: source)
        try Data("tampered".utf8).write(to: storage.url.appendingPathComponent("\(id)/0.candidate"))
        await #expect(throws: (any Error).self) { try await gate.prepare(transactionID: id) }
    }
}
