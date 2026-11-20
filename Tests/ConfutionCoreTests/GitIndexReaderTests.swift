import Foundation
import Testing
@testable import ConfutionCore

struct GitIndexReaderTests {
    private func git(_ arguments: [String], _ root: URL) async throws {
        let result = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/git"),
            arguments: ["-c", "core.hooksPath=/dev/null"] + arguments, directory: root,
            environment: ["PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"])
        #expect(result.exitCode == 0)
    }

    @Test func readsIndexNotWorktreeWithLiteralNestedSpecialPaths() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try await git(["init", "-q"], directory.url)
        let name = "Sources/:(glob)*\t\n名.swift"
        try directory.write(name, "staged source")
        try directory.write("Sources/other.swift", "other")
        try await git(["add", "--", "."], directory.url)
        try directory.write(name, "unstaged edits must not be read")
        let index = directory.url.appendingPathComponent(".git/index")
        let before = try Data(contentsOf: index)
        let reader = GitIndexReader()
        let blob = try await reader.read(projectRoot: directory.url.appendingPathComponent("Sources"), relativePath: ":(glob)*\t\n名.swift")
        #expect(blob.data == Data("staged source".utf8))
        #expect(blob.relativePath == ":(glob)*\t\n名.swift")
        #expect(blob.objectID.count == 40 || blob.objectID.count == 64)
        #expect(try Data(contentsOf: index) == before)
        await #expect(throws: (any Error).self) { _ = try await reader.read(projectRoot: directory.url, relativePath: "../escape") }
        await #expect(throws: (any Error).self) { _ = try await reader.read(projectRoot: directory.url, relativePath: "missing.swift") }
    }

    @Test func rejectsSymlinksAndBoundsBlobBytes() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try await git(["init", "-q"], directory.url)
        try directory.write("large.swift", String(repeating: "x", count: 256))
        try FileManager.default.createSymbolicLink(atPath: directory.url.appendingPathComponent("link.swift").path, withDestinationPath: "large.swift")
        try await git(["add", "--", "."], directory.url)
        let reader = GitIndexReader()
        await #expect(throws: (any Error).self) { _ = try await reader.read(projectRoot: directory.url, relativePath: "link.swift") }
        await #expect(throws: (any Error).self) { _ = try await reader.read(projectRoot: directory.url, relativePath: "large.swift", maxBytes: 128) }
    }

    @Test func preCancelledReadDoesNotRun() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await GitIndexReader().read(projectRoot: URL(fileURLWithPath: "/"), relativePath: "A.swift")
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func rejectsTraversalBeforeRepositoryAccess() async {
        for path in ["../outside", "/absolute", "nested/../outside", "a//b", "a/./b", "nul\0name"] {
            await #expect(throws: GitStatusError.malformed) {
                _ = try await GitIndexReader().read(projectRoot: URL(fileURLWithPath: "/nonexistent/confution"), relativePath: path)
            }
        }
    }

    @Test func missingPromisorBlobCannotExecuteRemoteCommand() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try await git(["init", "-q"], directory.url)
        let oid = String(repeating: "1", count: 40)
        try await git(["update-index", "--add", "--cacheinfo", "100644,\(oid),A.swift"], directory.url)
        try await git(["config", "remote.origin.promisor", "true"], directory.url)
        try await git(["config", "extensions.partialClone", "origin"], directory.url)
        try await git(["config", "protocol.ext.allow", "always"], directory.url)
        let sentinel = try directory.write("remote-helper", "#!/bin/sh\ntouch '\(directory.url.path)/EXECUTED'\nexit 1\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sentinel.path)
        try await git(["config", "remote.origin.url", "ext::\(sentinel.path)"], directory.url)
        await #expect(throws: (any Error).self) { _ = try await GitIndexReader().read(projectRoot: directory.url, relativePath: "A.swift") }
        _ = try? await GitStatusReader().status(projectRoot: directory.url)
        #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("EXECUTED").path))
    }

    @Test func refusesRemovedIndexEntryAndDoesNotExecuteFilters() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try await git(["init", "-q"], directory.url)
        try directory.write("A.swift", "struct A {}")
        try await git(["add", "--", "A.swift"], directory.url)
        try await git(["config", "filter.probe.clean", "touch SHOULD_NOT_EXECUTE; cat"], directory.url)
        try directory.write(".gitattributes", "*.swift filter=probe\n")
        let blob = try await GitIndexReader().read(projectRoot: directory.url, relativePath: "A.swift")
        #expect(blob.data == Data("struct A {}".utf8))
        #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("SHOULD_NOT_EXECUTE").path))
        // Removed index entries must not silently fall back to worktree bytes.
        try await git(["update-index", "--force-remove", "--", "A.swift"], directory.url)
        await #expect(throws: (any Error).self) { _ = try await GitIndexReader().read(projectRoot: directory.url, relativePath: "A.swift") }
    }
}
