import Foundation
import Testing
@testable import ConfutionCore

func changeSet(root: URL, path: String = "A.swift", original: String = "original", replacement: String = "changed") -> ChangeSet {
    ChangeSet(projectRoot: root, replacements: [FileReplacement(relativePath: path, expectedOriginalSHA256: FileDigest.sha256(Data(original.utf8)), replacement: Data(replacement.utf8))])
}

struct ChangeStoreTests {
    @Test func appliesAndRestoresExactBytes() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let file = try project.write("A.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(changeSet(root: project.url))
        #expect(try String(contentsOf: file, encoding: .utf8) == "changed")
        try await ChangeStore(storageDirectory: storage.url).restore(transactionID: id)
        #expect(try String(contentsOf: file, encoding: .utf8) == "original")
    }

    @Test func externalEditBlocksApply() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let file = try project.write("A.swift", "user edit")
        await #expect(throws: (any Error).self) {
            _ = try await ChangeStore(storageDirectory: storage.url).apply(changeSet(root: project.url))
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "user edit")
    }

    @Test func externalEditBlocksRestore() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let file = try project.write("A.swift", "original")
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(changeSet(root: project.url))
        try Data("user edit".utf8).write(to: file)
        await #expect(throws: (any Error).self) { try await store.restore(transactionID: id) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "user edit")
    }

    @Test func rejectsTraversalAndSymlink() async throws {
        let project = try TestDirectory(), storage = try TestDirectory(), outside = try TestDirectory()
        defer { project.remove(); storage.remove(); outside.remove() }
        let external = try outside.write("A.swift", "original")
        try FileManager.default.createSymbolicLink(at: project.url.appendingPathComponent("Link.swift"), withDestinationURL: external)
        for path in ["../A.swift", "/A.swift", "Link.swift", "a/../A.swift"] {
            await #expect(throws: (any Error).self) {
                _ = try await ChangeStore(storageDirectory: storage.url).apply(changeSet(root: project.url, path: path))
            }
        }
        #expect(try String(contentsOf: external, encoding: .utf8) == "original")
    }

    @Test func rejectsDuplicatePaths() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let file = try project.write("A.swift", "original")
        let item = changeSet(root: project.url).replacements[0]
        let changes = ChangeSet(projectRoot: project.url, replacements: [item, item])
        await #expect(throws: (any Error).self) {
            _ = try await ChangeStore(storageDirectory: storage.url).apply(changes)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "original")
    }
}
