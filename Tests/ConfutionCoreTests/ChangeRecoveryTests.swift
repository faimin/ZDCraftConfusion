import Foundation
import Testing
@testable import ConfutionCore

private enum SimulatedFailure: Error { case interrupted }

func twoFileChange(root: URL) -> ChangeSet {
    ChangeSet(projectRoot: root, replacements: ["A.swift", "B.swift"].map {
        FileReplacement(relativePath: $0, expectedOriginalSHA256: FileDigest.sha256(Data("original".utf8)), replacement: Data("changed".utf8))
    })
}

struct ChangeRecoveryTests {
    @Test func overLimitOriginalIsRejectedBeforeCreatingAnUnrecoverableTransaction() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let file = project.url.appendingPathComponent("A.swift")
        let original = Data(repeating: 65, count: PNGCarrier.maxCarrierBytes + 1)
        try original.write(to: file)
        let changes = ChangeSet(projectRoot: project.url, replacements: [
            .init(relativePath: "A.swift", expectedOriginalSHA256: FileDigest.sha256(original), replacement: Data("changed".utf8))
        ])
        let store = ChangeStore(storageDirectory: storage.url)
        await #expect(throws: (any Error).self) { try await store.apply(changes) }
        #expect(try Data(contentsOf: file) == original)
        #expect(try await store.pendingTransactions().isEmpty)
    }
    @Test func symlinkJournalAndBackupCannotAuthorizeRecovery() async throws {
        let project = try TestDirectory(), storage = try TestDirectory(), outside = try TestDirectory()
        defer { project.remove(); storage.remove(); outside.remove() }
        let source = try project.write("A.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(changeSet(root: project.url))
        let transaction = storage.url.appendingPathComponent(id.uuidString)
        let journal = transaction.appendingPathComponent("journal.json")
        let bytes = try Data(contentsOf: journal)
        let target = outside.url.appendingPathComponent("journal.json")
        try bytes.write(to: target)
        try FileManager.default.removeItem(at: journal)
        try FileManager.default.createSymbolicLink(at: journal, withDestinationURL: target)
        await #expect(throws: (any Error).self) { try await store.transactionSummary(id: id) }
        try FileManager.default.removeItem(at: journal)
        try bytes.write(to: journal)
        let backup = transaction.appendingPathComponent("0.backup")
        let externalBackup = try outside.write("backup", "original")
        try FileManager.default.removeItem(at: backup)
        try FileManager.default.createSymbolicLink(at: backup, withDestinationURL: externalBackup)
        await #expect(throws: (any Error).self) { try await store.restore(transactionID: id) }
        #expect(try Data(contentsOf: source) == Data("changed".utf8))
    }
    @Test func legacyJournalRemainsInspectableButCannotAuthorizeUnboundRecovery() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let source = try project.write("A.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(changeSet(root: project.url))
        let url = storage.url.appendingPathComponent("\(id)/journal.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["schemaVersion"] = 1
        json["rootIdentity"] = nil
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        #expect(try await store.transactionSummary(id: id).paths == ["A.swift"])
        #expect(try await store.pendingTransactions() == [id])
        await #expect(throws: (any Error).self) { try await store.restore(transactionID: id) }
        #expect(try Data(contentsOf: source) == Data("changed".utf8))
    }
    @Test func reopenedRecoveryRejectsReplacementRootWithMatchingBytes() async throws {
        let parent = try TestDirectory(), storage = try TestDirectory()
        defer { parent.remove(); storage.remove() }
        let root = parent.url.appendingPathComponent("project")
        let moved = parent.url.appendingPathComponent("moved")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("original".utf8).write(to: root.appendingPathComponent("A.swift"))
        let id = try await ChangeStore(storageDirectory: storage.url).apply(changeSet(root: root))
        try FileManager.default.moveItem(at: root, to: moved)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let replacement = root.appendingPathComponent("A.swift")
        try Data("changed".utf8).write(to: replacement)
        let reopened = ChangeStore(storageDirectory: storage.url)
        await #expect(throws: (any Error).self) { try await reopened.restore(transactionID: id) }
        #expect(try Data(contentsOf: replacement) == Data("changed".utf8))
        try FileManager.default.removeItem(at: root)
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: moved)
        await #expect(throws: (any Error).self) { try await reopened.restore(transactionID: id) }
        #expect(try Data(contentsOf: moved.appendingPathComponent("A.swift")) == Data("changed".utf8))
        try FileManager.default.removeItem(at: root)
        try FileManager.default.moveItem(at: moved, to: root)
        try await reopened.restore(transactionID: id)
        #expect(try Data(contentsOf: replacement) == Data("original".utf8))
    }
    @Test func unavailableStorageDoesNotModifySource() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let source = try project.write("A.swift", "original")
        let blockingFile = try storage.write("not-a-directory", "keep")
        let store = ChangeStore(storageDirectory: blockingFile)
        await #expect(throws: (any Error).self) {
            _ = try await store.apply(changeSet(root: project.url))
        }
        #expect(try String(contentsOf: source, encoding: .utf8) == "original")
        #expect(try String(contentsOf: blockingFile, encoding: .utf8) == "keep")
    }

    @Test func damagedBackupBlocksAllRestoreWrites() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let first = try project.write("A.swift", "original")
        let second = try project.write("B.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(twoFileChange(root: project.url))
        try Data("damaged".utf8).write(to: storage.url.appendingPathComponent("\(id)/1.backup"))
        await #expect(throws: (any Error).self) { try await store.restore(transactionID: id) }
        #expect(try String(contentsOf: first, encoding: .utf8) == "changed")
        #expect(try String(contentsOf: second, encoding: .utf8) == "changed")
    }
    @Test func brokenTransactionsDoNotHideHealthyRecovery() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url)
        let healthy = try await store.apply(changeSet(root: project.url))
        let corrupt = UUID(), missing = UUID(), future = UUID()
        try storage.write("\(corrupt)/journal.json", "broken")
        try storage.write("\(missing)/0.backup", "partial")
        try storage.write("\(future)/journal.json", "{\"schemaVersion\":999}")
        #expect(try await store.pendingTransactions() == [healthy])
        #expect(await store.recoveryDiagnostics.count == 3)
        try await store.restore(transactionID: healthy)
        #expect(try String(contentsOf: storage.url.appendingPathComponent("\(corrupt)/journal.json"), encoding: .utf8) == "broken")
    }

    @Test func sensitiveStorageHasPrivatePermissions() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let source = try project.write("A.swift", "original")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: storage.url.path)
        let id = try await ChangeStore(storageDirectory: storage.url).apply(changeSet(root: project.url))
        for (path, expected) in [(storage.url, 0o700), (storage.url.appendingPathComponent("\(id)"), 0o700), (storage.url.appendingPathComponent("\(id)/0.backup"), 0o600), (storage.url.appendingPathComponent("\(id)/journal.json"), 0o600)] {
            let permissions = try FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions] as? NSNumber
            #expect(permissions?.intValue == expected)
        }
    }
    @Test func previewShowsOriginalAndReplacementWithoutWriting() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let file = try project.write("A.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url)
        let preview = try await store.preview(changeSet(root: project.url))
        #expect(preview.first?.original == Data("original".utf8))
        #expect(preview.first?.replacement == Data("changed".utf8))
        #expect(try String(contentsOf: file, encoding: .utf8) == "original")
        let id = try await store.apply(changeSet(root: project.url))
        let summary = try await store.transactionSummary(id: id)
        #expect(summary.root.standardizedFileURL.path == project.url.standardizedFileURL.path)
        #expect(summary.paths == ["A.swift"])
    }
    @Test func failureAfterFirstFileIsRecoverable() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let first = try project.write("A.swift", "original")
        let second = try project.write("B.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url, beforeCommit: { index in
            if index == 1 { throw SimulatedFailure.interrupted }
        })
        await #expect(throws: SimulatedFailure.self) { _ = try await store.apply(twoFileChange(root: project.url)) }
        #expect(try String(contentsOf: first, encoding: .utf8) == "changed")
        #expect(try String(contentsOf: second, encoding: .utf8) == "original")
        let reopened = ChangeStore(storageDirectory: storage.url)
        let pending = try await reopened.pendingTransactions()
        #expect(pending.count == 1)
        let id = try #require(pending.first)
        try await reopened.restore(transactionID: id)
        #expect(try String(contentsOf: first, encoding: .utf8) == "original")
        #expect(try String(contentsOf: second, encoding: .utf8) == "original")
        #expect(try await reopened.pendingTransactions().isEmpty)
    }

    @Test func corruptJournalBlocksRestoreWithoutOverwrite() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let file = try project.write("A.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(changeSet(root: project.url))
        let journal = storage.url.appendingPathComponent("\(id)/journal.json")
        try Data("corrupt".utf8).write(to: journal)
        await #expect(throws: (any Error).self) { try await store.restore(transactionID: id) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "changed")
        #expect(try String(contentsOf: journal, encoding: .utf8) == "corrupt")
    }

    @Test func restoreIsIdempotent() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let file = try project.write("A.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(changeSet(root: project.url))
        try await store.restore(transactionID: id)
        try await store.restore(transactionID: id)
        #expect(try String(contentsOf: file, encoding: .utf8) == "original")
    }

    @Test func interruptedRestoreResumes() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let first = try project.write("A.swift", "original")
        let second = try project.write("B.swift", "original")
        let id = try await ChangeStore(storageDirectory: storage.url).apply(twoFileChange(root: project.url))
        let interrupted = ChangeStore(storageDirectory: storage.url, beforeCommit: { index in
            if index == 1 { throw SimulatedFailure.interrupted }
        })
        await #expect(throws: SimulatedFailure.self) { try await interrupted.restore(transactionID: id) }
        #expect(try String(contentsOf: first, encoding: .utf8) == "original")
        #expect(try String(contentsOf: second, encoding: .utf8) == "changed")
        try await ChangeStore(storageDirectory: storage.url).restore(transactionID: id)
        #expect(try String(contentsOf: second, encoding: .utf8) == "original")
    }
}
