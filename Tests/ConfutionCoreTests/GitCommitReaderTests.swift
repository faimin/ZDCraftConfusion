import Foundation
import Testing
@testable import ConfutionCore

struct GitCommitReaderTests {
    private func git(_ args: [String], root: URL) async throws -> Data {
        let result = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/git"), arguments: ["-c", "core.hooksPath=/dev/null"] + args,
            directory: root, environment: ["PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"])
        #expect(result.exitCode == 0)
        return result.output
    }

    @Test func readsPinnedCommitNotIndexOrWorktreeFromNestedRoot() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        _ = try await git(["init", "-q"], root: directory.url)
        try directory.write("Sources/name\n名.swift", "struct Historical {}")
        _ = try await git(["add", "--", "."], root: directory.url)
        _ = try await git(["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "first", "--no-gpg-sign"], root: directory.url)
        let reader = GitCommitReader()
        let root = directory.url.appendingPathComponent("Sources")
        let commit = try await reader.resolve(root: root, revision: "HEAD")
        let indexBefore = try Data(contentsOf: directory.url.appendingPathComponent(".git/index"))
        let original = try await reader.read(root: root, commitID: commit, relativePath: "name\n名.swift")
        #expect(try Data(contentsOf: directory.url.appendingPathComponent(".git/index")) == indexBefore)
        try directory.write("Sources/name\n名.swift", "struct Index {}")
        _ = try await git(["add", "--", "."], root: directory.url)
        try directory.write("Sources/name\n名.swift", "struct Worktree {}")
        let blob = try await reader.read(root: root, commitID: commit, relativePath: "name\n名.swift")
        #expect(blob.data == Data("struct Historical {}".utf8))
        #expect(blob.commitID == commit)
        #expect(blob.relativePath == "name\n名.swift")
        #expect(blob.objectID == original.objectID)
        await #expect(throws: (any Error).self) { _ = try await reader.read(root: root, commitID: commit, relativePath: "missing.swift") }
    }

    @Test func rejectsSymlinksAndOversizedHistoricalObjects() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        _ = try await git(["init", "-q"], root: directory.url)
        try directory.write("A.swift", String(repeating: "a", count: 256))
        try FileManager.default.createSymbolicLink(atPath: directory.url.appendingPathComponent("link.swift").path, withDestinationPath: "A.swift")
        _ = try await git(["add", "--", "."], root: directory.url)
        _ = try await git(["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture", "--no-gpg-sign"], root: directory.url)
        let reader = GitCommitReader()
        let commit = try await reader.resolve(root: directory.url, revision: "HEAD")
        await #expect(throws: GitStatusError.malformed) { _ = try await reader.read(root: directory.url, commitID: commit, relativePath: "link.swift") }
        await #expect(throws: GitStatusError.limitExceeded) { _ = try await reader.read(root: directory.url, commitID: commit, relativePath: "A.swift", maxBytes: 128) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await reader.read(root: directory.url, commitID: commit, relativePath: "A.swift")
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func rejectsOptionsInvalidObjectIDsAndTraversal() async {
        let reader = GitCommitReader()
        let root = URL(fileURLWithPath: "/nonexistent")
        await #expect(throws: GitStatusError.malformed) { _ = try await reader.resolve(root: root, revision: "--help") }
        await #expect(throws: GitStatusError.malformed) { _ = try await reader.read(root: root, commitID: "HEAD", relativePath: "A.swift") }
        await #expect(throws: GitStatusError.malformed) { _ = try await reader.read(root: root, commitID: String(repeating: "a", count: 40), relativePath: "../escape") }
    }
}
