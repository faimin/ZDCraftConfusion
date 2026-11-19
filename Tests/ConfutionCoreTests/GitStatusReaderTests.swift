import Foundation
import Testing
@testable import ConfutionCore

struct GitStatusReaderTests {
    @Test func statusNeverExecutesRepositoryCleanFilter() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try git(["init", "-q"], at: directory.url)
        try directory.write("A.swift", "struct Original {}")
        try git(["add", "--", "A.swift"], at: directory.url)
        try git(["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture", "--no-gpg-sign"], at: directory.url)
        try directory.write(".gitattributes", "*.swift filter=probe\n")
        let marker = directory.url.appendingPathComponent("EXECUTED")
        try git(["config", "filter.probe.clean", "touch '\(marker.path)'; cat"], at: directory.url)
        try git(["config", "filter.probe.process", "touch '\(marker.path)'; exit 1"], at: directory.url)
        try directory.write("A.swift", "struct ChangedWithLongerName {}")
        await #expect(throws: GitReadError.unsafeConfiguration) { _ = try await GitStatusReader().status(projectRoot: directory.url) }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }
    @Test func boundsOutputTimeoutAndCancelsOwnedProcess() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let noisy = try directory.write("noisy", "#!/bin/sh\nwhile :; do printf 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'; done\n")
        let slow = try directory.write("slow", "#!/bin/sh\nexec /bin/sleep 10\n")
        for url in [noisy, slow] { try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path) }
        await #expect(throws: GitStatusError.limitExceeded) {
            _ = try await GitStatusReader(executable: noisy, maxOutputBytes: 128).status(projectRoot: directory.url)
        }
        await #expect(throws: GitReadError.timedOut) {
            _ = try await GitStatusReader(executable: slow, timeout: .milliseconds(100)).status(projectRoot: directory.url)
        }
        let task = Task { try await GitStatusReader(executable: slow).status(projectRoot: directory.url) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
    @Test func incrementalScopeExcludesConflictsDeletedAndUnscannedFiles() throws {
        let root = URL(fileURLWithPath: "/synthetic")
        let files = ["edited.swift", "conflict.swift", "deleted.swift", "clean.swift"].map {
            SourceFileSnapshot(relativePath: $0, byteCount: 3, sha256: "hash")
        }
        let snapshot = ProjectSnapshot(root: root, files: files, skippedPaths: [])
        let entries = [
            GitStatusEntry(indexStatus: " ", worktreeStatus: "M", path: "edited.swift", originalPath: nil),
            GitStatusEntry(indexStatus: "U", worktreeStatus: "U", path: "conflict.swift", originalPath: nil),
            GitStatusEntry(indexStatus: "D", worktreeStatus: " ", path: "deleted.swift", originalPath: nil),
            GitStatusEntry(indexStatus: "?", worktreeStatus: "?", path: "binary.bin", originalPath: nil)
        ]
        let scoped = try GitIncrementalScope.snapshot(snapshot, status: .init(projectRoot: root, entries: entries))
        #expect(scoped.files.map(\.relativePath) == ["edited.swift"])
        #expect(throws: (any Error).self) {
            _ = try GitIncrementalScope.snapshot(snapshot, status: .init(projectRoot: URL(fileURLWithPath: "/other"), entries: entries))
        }
    }
    private func git(_ args: [String], at root: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-c", "core.hooksPath=/dev/null"] + args
        process.currentDirectoryURL = root
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": root.path, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"]
        try process.run(); process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test func readsRealChangesWithoutUpdatingIndexAndFiltersNestedProject() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try git(["init", "-q"], at: directory.url)
        try directory.write("Sources/old name.swift", "struct Old {}")
        try directory.write("Sources/deleted.swift", "struct Deleted {}")
        try directory.write("Sources/edited.swift", "struct Edited {}")
        try git(["add", "--", "."], at: directory.url)
        try git(["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture", "--no-gpg-sign"], at: directory.url)
        try git(["mv", "--", "Sources/old name.swift", "Sources/new\n名.swift"], at: directory.url)
        try FileManager.default.removeItem(at: directory.url.appendingPathComponent("Sources/deleted.swift"))
        try directory.write("Sources/edited.swift", "struct ExternalEdit {}")
        try directory.write("Sources/new\tfile.dart", "class New {}")
        try directory.write("Outside.swift", "outside")
        let index = directory.url.appendingPathComponent(".git/index")
        let originalIndex = try Data(contentsOf: index)
        let result = try await GitStatusReader().status(projectRoot: directory.url.appendingPathComponent("Sources"))
        #expect(result.projectRoot == directory.url.appendingPathComponent("Sources").standardizedFileURL.resolvingSymlinksInPath())
        #expect(Set(result.entries.map(\.path)) == ["new\n名.swift", "deleted.swift", "edited.swift", "new\tfile.dart"])
        #expect(result.entries.first(where: { $0.path == "new\n名.swift" })?.originalPath == "old name.swift")
        #expect(result.entries.first(where: { $0.path == "deleted.swift" })?.isDeleted == true)
        #expect(try Data(contentsOf: index) == originalIndex)
    }

    @Test func failsOutsideRepositoryAndHonorsCancellation() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        await #expect(throws: (any Error).self) { _ = try await GitStatusReader().status(projectRoot: directory.url) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await GitStatusReader().status(projectRoot: directory.url)
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}
