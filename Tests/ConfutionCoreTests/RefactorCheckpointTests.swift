import Foundation
import Testing
@testable import ConfutionCore

struct RefactorCheckpointTests {
    @Test func reviewedDeletionRejectsChangedRecordAndPreservesOtherFiles() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("project/A.swift", "original")
        let snapshot = try await ProjectScanner().scan(root: directory.url.appendingPathComponent("project"), options: .init())
        let provenance = CandidateProvenance(providerID: UUID(), modelID: "fixture", templateVersion: "v1")
        let state = directory.url.appendingPathComponent("state")
        let store = RefactorCheckpointStore(directory: state)
        let id = try await store.create(snapshot: snapshot, paths: ["A.swift"], provenance: provenance)
        let other = try await store.create(snapshot: snapshot, paths: ["A.swift"], provenance: provenance)
        let before = try await store.summary(id: id)
        try await store.record(.extract(output: "candidate", relativePath: "A.swift", originalSHA256: snapshot.files[0].sha256, provenance: provenance), id: id)
        await #expect(throws: (any Error).self) { try await store.delete(id: id, expectedRevision: before.revision) }
        let current = try await store.summary(id: id)
        #expect(current.revision != before.revision)
        try await store.delete(id: id, expectedRevision: current.revision)
        #expect(try await store.identifiers() == [other])
        #expect(try String(contentsOf: directory.url.appendingPathComponent("project/A.swift"), encoding: .utf8) == "original")
        #expect(try await store.summary(id: other).completedCount == 0)
    }

    @Test func deletionRejectsCorruptionSymlinkAndPreCancellation() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("project/A.swift", "original")
        let snapshot = try await ProjectScanner().scan(root: directory.url.appendingPathComponent("project"), options: .init())
        let store = RefactorCheckpointStore(directory: directory.url.appendingPathComponent("state"))
        let id = try await store.create(snapshot: snapshot, paths: ["A.swift"], provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        let summary = try await store.summary(id: id)
        let file = directory.url.appendingPathComponent("state/\(id).json")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await store.delete(id: id, expectedRevision: summary.revision)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        try Data("broken".utf8).write(to: file)
        await #expect(throws: (any Error).self) { try await store.delete(id: id, expectedRevision: summary.revision) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "broken")
        try FileManager.default.removeItem(at: file)
        let target = try directory.write("keep", "do not delete")
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        await #expect(throws: (any Error).self) { try await store.delete(id: id, expectedRevision: summary.revision) }
        #expect(try String(contentsOf: target, encoding: .utf8) == "do not delete")
    }
    @Test func summaryShowsScopeAndProgressWithoutAuthorizingOrReadingProject() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("project/A.swift", "original")
        let root = directory.url.appendingPathComponent("project")
        let snapshot = try await ProjectScanner().scan(root: root, options: .init())
        let provenance = CandidateProvenance(providerID: UUID(), modelID: "fixture", templateVersion: "v1")
        let store = RefactorCheckpointStore(directory: directory.url.appendingPathComponent("state"))
        let id = try await store.create(snapshot: snapshot, paths: ["A.swift"], provenance: provenance)
        try await store.record(.extract(output: "changed", relativePath: "A.swift", originalSHA256: snapshot.files[0].sha256, provenance: provenance), id: id)
        try FileManager.default.removeItem(at: root)
        let summary = try await store.summary(id: id)
        #expect(summary.id == id)
        #expect(summary.root == root)
        #expect(summary.paths == ["A.swift"])
        #expect(summary.completedCount == 1)
        #expect(summary.candidateBytes == 7)
        #expect(summary.provenance == provenance)
    }
    @Test func listsCheckpointIDsWithoutDeletingCorruptRecords() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let id = UUID()
        try directory.write("\(id).json", "broken")
        try directory.write("unrelated.txt", "keep")
        let store = RefactorCheckpointStore(directory: directory.url)
        #expect(try await store.identifiers() == [id])
        #expect(try String(contentsOf: directory.url.appendingPathComponent("\(id).json"), encoding: .utf8) == "broken")
    }
    @Test func restartRetainsCandidatesAndComputesRemainingWithoutSending() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("project/A.swift", "struct A {}")
        try directory.write("project/B.swift", "struct B {}")
        let snapshot = try await ProjectScanner().scan(root: directory.url.appendingPathComponent("project"), options: .init())
        let provenance = CandidateProvenance(providerID: UUID(), modelID: "fixture", templateVersion: "refactor-v1")
        let storeURL = directory.url.appendingPathComponent("checkpoints")
        let store = RefactorCheckpointStore(directory: storeURL)
        let id = try await store.create(snapshot: snapshot, paths: ["A.swift", "B.swift"], provenance: provenance)
        let candidate = try RefactorCandidate.extract(output: "struct ChangedA {}", relativePath: "A.swift",
            originalSHA256: try #require(snapshot.files.first(where: { $0.relativePath == "A.swift" })).sha256, provenance: provenance)
        try await store.record(candidate, id: id)
        await #expect(throws: (any Error).self) { try await store.record(candidate, id: id) }
        let restarted = RefactorCheckpointStore(directory: storeURL)
        let state = try await restarted.resume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], provenance: provenance)
        #expect(state.remainingPaths == ["B.swift"])
        #expect(state.candidates.first?.replacement.replacement == Data("struct ChangedA {}".utf8))
        #expect(state.candidates.first?.isSyntaxVerified == false)
        let file = storeURL.appendingPathComponent("\(id).json")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(try String(contentsOf: directory.url.appendingPathComponent("project/A.swift"), encoding: .utf8) == "struct A {}")
        try directory.write("project/A.swift", "external edit")
        await #expect(throws: (any Error).self) {
            _ = try await restarted.resume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], provenance: provenance)
        }
    }

    @Test func corruptOrFutureCheckpointCannotBeOverwritten() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("project/A.swift", "original")
        let snapshot = try await ProjectScanner().scan(root: directory.url.appendingPathComponent("project"), options: .init())
        let provenance = CandidateProvenance(providerID: UUID(), modelID: "fixture", templateVersion: "v1")
        let storeURL = directory.url.appendingPathComponent("checkpoints")
        let store = RefactorCheckpointStore(directory: storeURL)
        let id = try await store.create(snapshot: snapshot, paths: ["A.swift"], provenance: provenance)
        let candidate = try RefactorCandidate.extract(output: "changed", relativePath: "A.swift", originalSHA256: snapshot.files[0].sha256, provenance: provenance)
        let file = storeURL.appendingPathComponent("\(id).json")
        for bytes in [Data("broken".utf8), Data("{\"schemaVersion\":999}".utf8)] {
            try bytes.write(to: file)
            await #expect(throws: (any Error).self) { try await store.record(candidate, id: id) }
            #expect(try Data(contentsOf: file) == bytes)
        }
    }

    @Test func differentModelOrScopeCannotResume() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("A.swift", "original")
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        let provenance = CandidateProvenance(providerID: UUID(), modelID: "fixture", templateVersion: "v1")
        let store = RefactorCheckpointStore(directory: directory.url.appendingPathComponent("state"))
        let id = try await store.create(snapshot: snapshot, paths: ["A.swift"], provenance: provenance)
        await #expect(throws: (any Error).self) {
            _ = try await store.resume(id: id, snapshot: snapshot, paths: ["A.swift"], provenance: .init(providerID: provenance.providerID, modelID: "other", templateVersion: "v1"))
        }
        await #expect(throws: (any Error).self) { _ = try await store.resume(id: id, snapshot: snapshot, paths: [], provenance: provenance) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await store.resume(id: id, snapshot: snapshot, paths: ["A.swift"], provenance: provenance)
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}
