import Foundation
import Testing
@testable import ConfutionCore

struct LocalRefactorConsentTests {
    @Test func immutableLocalApprovalBindsFilesAndRejectsReplacedExecutable() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let source = try directory.write("project/A.swift", "struct A {}")
        let runtime = try directory.write("runtime", "trusted-fixture")
        let model = try directory.write("model.gguf", "model-fixture")
        let configuration = try LocalModelConfiguration(name: "Local", model: model, executable: runtime)
        let root = source.deletingLastPathComponent()
        let snapshot = ProjectSnapshot(root: root, files: [.init(relativePath: "A.swift", byteCount: 11, sha256: FileDigest.sha256(Data("struct A {}".utf8)))], skippedPaths: [])
        let gate = LocalRefactorConsentGate()
        let approval = try await gate.prepare(snapshot: snapshot, paths: ["A.swift"], configuration: configuration)
        #expect(approval.paths == ["A.swift"])
        #expect(approval.executable.lastPathComponent == "runtime")
        try Data("changed-executable".utf8).write(to: runtime)
        await #expect(throws: (any Error).self) { _ = try await gate.confirm(id: approval.id) }
        await #expect(throws: (any Error).self) { _ = try await gate.confirm(id: approval.id) }
    }

    @Test func invalidPathsAndDismissedApprovalNeverLaunch() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let model = try directory.write("model.gguf", "fixture")
        let runtime = try directory.write("runtime", "fixture")
        let configuration = try LocalModelConfiguration(name: "local", model: model, executable: runtime)
        let snapshot = ProjectSnapshot(root: directory.url, files: [.init(relativePath: "A.swift", byteCount: 0, sha256: "hash")], skippedPaths: [])
        let gate = LocalRefactorConsentGate()
        await #expect(throws: (any Error).self) { _ = try await gate.prepare(snapshot: snapshot, paths: ["../outside"], configuration: configuration) }
        let approval = try await gate.prepare(snapshot: snapshot, paths: ["A.swift"], configuration: configuration)
        await gate.discard(id: approval.id)
        await #expect(throws: (any Error).self) { _ = try await gate.confirm(id: approval.id) }
    }
}
