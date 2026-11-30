import Foundation
import Testing
@testable import ConfutionCore

struct LocalRefactorConsentTests {
    @Test func localCheckpointResumesOnlyRemainingFileAndBindsRuntime() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("project/A.swift", "struct A {}")
        try directory.write("project/B.swift", "struct B {}")
        let snapshot = try await ProjectScanner().scan(root: directory.url.appendingPathComponent("project"), options: .init())
        let model = directory.url.appendingPathComponent("model.gguf")
        try Data([71, 71, 85, 70, 3, 0, 0, 0] + [UInt8](repeating: 0, count: 16)).write(to: model)
        let counter = directory.url.appendingPathComponent("calls").path
        let runtime = try directory.write("runtime", """
        #!/bin/sh
        if [ "$1" = '--help' ]; then echo '--offline --single-turn --no-display-prompt --no-conversation --simple-io --color --model --file --n-predict --ctx-size'; exit 0; fi
        count=0
        [ ! -f '\(counter)' ] || count=$(cat '\(counter)')
        count=$((count + 1))
        echo "$count" > '\(counter)'
        [ "$count" != 2 ] || exit 1
        echo 'struct Candidate {}'
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: runtime.path)
        let config = try LocalModelConfiguration(name: "fixture", model: model, executable: runtime)
        let store = RefactorCheckpointStore(directory: directory.url.appendingPathComponent("state"))
        let gate = LocalRefactorConsentGate(checkpointStore: store)
        let approval = try await gate.prepare(snapshot: snapshot, paths: ["A.swift", "B.swift"], configuration: config, saveCheckpoint: true)
        let first = try await gate.confirm(id: approval.id)
        #expect(first.candidates.count == 1)
        #expect(first.failures.map(\.relativePath) == ["B.swift"])
        let id = try #require(first.checkpointID)
        let resumed = try await gate.prepareResume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], configuration: config)
        #expect(resumed.paths == ["B.swift"])
        #expect(resumed.restoredCandidates.count == 1)
        try directory.write("project/A.swift", "changed after approval")
        await #expect(throws: (any Error).self) { _ = try await gate.confirm(id: resumed.id) }
        #expect(try String(contentsOfFile: counter, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "2")
        try directory.write("project/A.swift", "struct A {}")
        let fresh = try await gate.prepareResume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], configuration: config)
        let result = try await gate.confirm(id: fresh.id)
        #expect(result.candidates.map(\.replacement.relativePath) == ["A.swift", "B.swift"])
        #expect(try String(contentsOfFile: counter, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "3")
        try Data("replaced runtime".utf8).write(to: runtime)
        await #expect(throws: (any Error).self) {
            _ = try await gate.prepareResume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], configuration: config)
        }
    }
    @Test func localGateForwardsProtectionAndBindsItToProvenance() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("project/A.swift", "struct A {}")
        try directory.write("project/B.swift", "struct B {}")
        let snapshot = try await ProjectScanner().scan(root: directory.url.appendingPathComponent("project"), options: .init())
        let model = directory.url.appendingPathComponent("model.gguf")
        try Data([71, 71, 85, 70, 3, 0, 0, 0] + [UInt8](repeating: 0, count: 16)).write(to: model)
        let runtime = try directory.write("runtime", """
        #!/bin/sh
        if [ "$1" = '--help' ]; then echo '--offline --single-turn --no-display-prompt --no-conversation --simple-io --color --model --file --n-predict --ctx-size'; exit 0; fi
        echo 'struct Candidate {}'
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: runtime.path)
        let config = try LocalModelConfiguration(name: "fixture", model: model, executable: runtime)
        let protection = try RefactorProtection(symbols: ["A"])
        let gate = LocalRefactorConsentGate()
        let approval = try await gate.prepare(snapshot: snapshot, paths: ["A.swift", "B.swift"], configuration: config, protection: protection)
        #expect(approval.protection == protection)
        let result = try await gate.confirm(id: approval.id)
        #expect(result.failures.map(\.relativePath) == ["A.swift"])
        #expect(result.failures.map(\.kind) == [.protectedSymbolChanged])
        #expect(result.candidates.map(\.replacement.relativePath) == ["B.swift"])
        #expect(result.candidates.allSatisfy { $0.provenance.templateVersion.hasPrefix("refactor-v1-local-") && $0.provenance.templateVersion.contains("+protect-") })
    }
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
