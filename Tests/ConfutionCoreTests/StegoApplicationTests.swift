import Foundation
import Testing
@testable import ConfutionCore

struct StegoApplicationTests {
    private var png: Data { Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=")! }

    @Test func oversizedChangedResourceIsRejectedByBoundBeforeDigest() async throws {
        let dir = try TestDirectory()
        defer { dir.remove() }
        let root = dir.url.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("a.png")
        try png.write(to: url)
        let gate = StegoApplication(store: ChangeStore(storageDirectory: dir.url.appendingPathComponent("backup")))
        let output = try PNGCarrier.embed(StegoContainer.seal(Data(), key: StegoContainer.generateKey()), in: png)
        let approval = try await gate.prepare(root: root, replacements: [.init(relativePath: "a.png", expectedOriginalSHA256: FileDigest.sha256(png), replacement: output)])
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(PNGCarrier.maxCarrierBytes + 1)); try handle.close()
        await #expect(throws: StegoError.self) { try await gate.confirm(id: approval.id) }
    }

    @Test func rootSubstitutionDuringCommitDoesNotRedirectWrites() async throws {
        let dir = try TestDirectory()
        defer { dir.remove() }
        let root = dir.url.appendingPathComponent("project"), other = dir.url.appendingPathComponent("other")
        for folder in [root, other] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png.write(to: folder.appendingPathComponent("a.png"))
        }
        let moved = dir.url.appendingPathComponent("moved")
        let store = ChangeStore(storageDirectory: dir.url.appendingPathComponent("backup"), beforeCommit: { _ in
            try FileManager.default.moveItem(at: root, to: moved)
            try FileManager.default.createSymbolicLink(at: root, withDestinationURL: other)
        })
        let gate = StegoApplication(store: store)
        let output = try PNGCarrier.embed(StegoContainer.seal(Data(), key: StegoContainer.generateKey()), in: png)
        let approval = try await gate.prepare(root: root, replacements: [.init(relativePath: "a.png", expectedOriginalSHA256: FileDigest.sha256(png), replacement: output)])
        await #expect(throws: (any Error).self) { try await gate.confirm(id: approval.id) }
        #expect(try Data(contentsOf: other.appendingPathComponent("a.png")) == png)
    }

    @Test func interruptedBatchIsDiscoverableAndRestorableWithoutKey() async throws {
        let dir = try TestDirectory()
        defer { dir.remove() }
        let root = dir.url.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["a.png", "b.png"] { try png.write(to: root.appendingPathComponent(name)) }
        let outputs = try StegoShard.embed(Data("resource".utf8), key: StegoContainer.generateKey(), carriers: [png, png])
        let backup = dir.url.appendingPathComponent("backup")
        let failingStore = ChangeStore(storageDirectory: backup, beforeCommit: { index in
            if index == 1 { throw StegoError.invalidContainer }
        })
        let gate = StegoApplication(store: failingStore)
        let replacements = zip(["a.png", "b.png"], outputs).map { FileReplacement(relativePath: $0, expectedOriginalSHA256: FileDigest.sha256(png), replacement: $1) }
        let approval = try await gate.prepare(root: root, replacements: replacements)
        await #expect(throws: StegoError.self) { try await gate.confirm(id: approval.id) }
        #expect(try Data(contentsOf: root.appendingPathComponent("a.png")) == outputs[0])
        #expect(try Data(contentsOf: root.appendingPathComponent("b.png")) == png)
        let reopened = ChangeStore(storageDirectory: backup)
        let pending = try await reopened.pendingTransactions()
        #expect(pending.count == 1)
        try await reopened.restore(transactionID: #require(pending.first))
        for name in ["a.png", "b.png"] { #expect(try Data(contentsOf: root.appendingPathComponent(name)) == png) }
    }

    @Test func approvedResourceBatchAppliesAndRestoresExactOriginals() async throws {
        let dir = try TestDirectory()
        defer { dir.remove() }
        let root = dir.url.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["a.png", "b.png"] { try png.write(to: root.appendingPathComponent(name)) }
        let outputs = try StegoShard.embed(Data("private".utf8), key: StegoContainer.generateKey(), carriers: [png, png])
        let store = ChangeStore(storageDirectory: dir.url.appendingPathComponent("backups"))
        let gate = StegoApplication(store: store)
        let replacements = zip(["a.png", "b.png"], outputs).map { FileReplacement(relativePath: $0, expectedOriginalSHA256: FileDigest.sha256(png), replacement: $1) }
        let approval = try await gate.prepare(root: root, replacements: replacements)
        #expect(try Data(contentsOf: root.appendingPathComponent("a.png")) == png)
        #expect(approval.previews.count == 2)
        let transaction = try await gate.confirm(id: approval.id)
        #expect(try Data(contentsOf: root.appendingPathComponent("a.png")) == outputs[0])
        await #expect(throws: (any Error).self) { try await gate.confirm(id: approval.id) }
        try await store.restore(transactionID: transaction)
        for name in ["a.png", "b.png"] { #expect(try Data(contentsOf: root.appendingPathComponent(name)) == png) }
    }

    @Test func conflictDiscardAndRootReplacementRefuseWrites() async throws {
        let dir = try TestDirectory()
        defer { dir.remove() }
        let root = dir.url.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("a.png")
        try png.write(to: file)
        let output = try PNGCarrier.embed(StegoContainer.seal(Data(), key: StegoContainer.generateKey()), in: png)
        let gate = StegoApplication(store: ChangeStore(storageDirectory: dir.url.appendingPathComponent("backups")))
        let replacement = FileReplacement(relativePath: "a.png", expectedOriginalSHA256: FileDigest.sha256(png), replacement: output)
        let discarded = try await gate.prepare(root: root, replacements: [replacement])
        await gate.discard(id: discarded.id)
        await #expect(throws: (any Error).self) { try await gate.confirm(id: discarded.id) }
        let conflict = try await gate.prepare(root: root, replacements: [replacement])
        try Data("external".utf8).write(to: file)
        await #expect(throws: (any Error).self) { try await gate.confirm(id: conflict.id) }
        #expect(try Data(contentsOf: file) == Data("external".utf8))
        try png.write(to: file)
        let replaced = try await gate.prepare(root: root, replacements: [replacement])
        try FileManager.default.moveItem(at: root, to: dir.url.appendingPathComponent("old"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try png.write(to: file)
        await #expect(throws: (any Error).self) { try await gate.confirm(id: replaced.id) }
        #expect(try Data(contentsOf: file) == png)
        await #expect(throws: (any Error).self) { try await gate.prepare(root: root, replacements: []) }
        await #expect(throws: (any Error).self) { try await gate.prepare(root: root, replacements: [.init(relativePath: "a.png", expectedOriginalSHA256: FileDigest.sha256(png), replacement: Data("plaintext".utf8))]) }
    }
}
