import Foundation
import Testing
@testable import ConfutionCore

struct GitBaselineReportTests {
    @Test func classifiesBothSidesAndKeepsDeletedBinaryVisible() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        func git(_ args: [String]) async throws {
            let result = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/git"),
                arguments: ["-c", "core.hooksPath=/dev/null"] + args, directory: directory.url,
                environment: ["PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"])
            #expect(result.exitCode == 0)
        }
        try await git(["init", "-q"])
        try directory.write("deleted.bin", "binary\0payload")
        try directory.write("changed.swift", "old\n")
        try await git(["add", "--", "."])
        let commitArgs = ["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture", "--no-gpg-sign"]
        try await git(commitArgs)
        let reader = GitCommitReader()
        let base = try await reader.resolve(root: directory.url, revision: "HEAD")
        try await git(["rm", "--", "deleted.bin"])
        try directory.write("changed.swift", "new\n")
        try directory.write("invalid.bin", "placeholder")
        try Data([255]).write(to: directory.url.appendingPathComponent("invalid.bin"))
        try directory.write("large.txt", String(repeating: "x", count: 65))
        try directory.write("pointer.swift", "version https://git-lfs.github.com/spec/v1\noid sha256:\(String(repeating: "a", count: 64))\nsize 123\n")
        try FileManager.default.createSymbolicLink(atPath: directory.url.appendingPathComponent("link").path, withDestinationPath: "changed.swift")
        try await git(["add", "--", "."])
        try await git(commitArgs)
        let target = try await reader.resolve(root: directory.url, revision: "HEAD")
        let indexBefore = try Data(contentsOf: directory.url.appendingPathComponent(".git/index"))
        let report = try await reader.report(root: directory.url, baseCommitID: base, targetCommitID: target, maxBlobBytes: 64)
        #expect(report.baseCommitID == base)
        #expect(report.targetCommitID == target)
        #expect(report.items.map(\.entry.path) == ["changed.swift", "deleted.bin", "invalid.bin", "large.txt", "link", "pointer.swift"])
        #expect(report.items.map(\.classification) == [.text, .binary, .binary, .oversized, .unsupported, .oversized])
        let fullReport = try await reader.report(root: directory.url, baseCommitID: base, targetCommitID: target)
        #expect(fullReport.items.last?.classification == .lfsPointer)
        #expect(try Data(contentsOf: directory.url.appendingPathComponent(".git/index")) == indexBefore)
        await #expect(throws: GitStatusError.limitExceeded) {
            _ = try await reader.report(root: directory.url, baseCommitID: base, targetCommitID: target, maxEntries: 2)
        }
        await #expect(throws: GitStatusError.limitExceeded) {
            _ = try await reader.report(root: directory.url, baseCommitID: base, targetCommitID: target, maxBlobBytes: 64, maxTotalReadBytes: 64)
        }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await reader.report(root: directory.url, baseCommitID: base, targetCommitID: target)
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}
