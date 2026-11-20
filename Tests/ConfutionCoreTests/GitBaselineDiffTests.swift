import Foundation
import Testing
@testable import ConfutionCore

struct GitBaselineDiffTests {
    @Test func parsesRawNULDiffAndClassifiesUnsupportedModes() throws {
        let zero = String(repeating: "0", count: 40)
        let old = String(repeating: "a", count: 40)
        let new = String(repeating: "b", count: 40)
        let data = Data(":100644 100644 \(old) \(new) M\0name\n名.swift\0:000000 160000 \(zero) \(new) A\0dependency\0:100644 000000 \(old) \(zero) D\0removed.swift\0".utf8)
        let entries = try GitBaselineDiff.parse(data)
        #expect(entries.map(\.path) == ["name\n名.swift", "dependency", "removed.swift"])
        #expect(entries.map(\.canReadTargetBlob) == [true, false, false])
        #expect(entries[0].targetObjectID == new)
        #expect(entries[2].change == "D")
        #expect(throws: GitStatusError.malformed) { _ = try GitBaselineDiff.parse(data.dropLast()) }
        #expect(throws: GitStatusError.limitExceeded) { _ = try GitBaselineDiff.parse(data, maxEntries: 1) }
        #expect(throws: GitStatusError.malformed) { _ = try GitBaselineDiff.parse(Data(":100644 100644 \(old) \(new) M\0../outside\0".utf8)) }
    }

    @Test func readsCommitToCommitChangesWithoutWorktreeSubstitution() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        func git(_ args: [String]) async throws {
            let result = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/git"),
                arguments: ["-c", "core.hooksPath=/dev/null"] + args, directory: directory.url,
                environment: ["PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"])
            #expect(result.exitCode == 0)
        }
        try await git(["init", "-q"])
        try directory.write("A.swift", "struct Old {}")
        try directory.write("Nested/B.swift", "struct OriginalB {}")
        try directory.write("removed\n名.swift", "removed\n")
        try await git(["add", "--", "."])
        let commitArgs = ["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture", "--no-gpg-sign"]
        try await git(commitArgs)
        let reader = GitCommitReader()
        let base = try await reader.resolve(root: directory.url, revision: "HEAD")
        try directory.write("A.swift", "struct New {}")
        try directory.write("Nested/B.swift", "struct NewB {}")
        try directory.write("binary.dat", "binary\0data")
        try await git(["rm", "--", "removed\n名.swift"])
        try await git(["add", "--", "."])
        try await git(commitArgs)
        let target = try await reader.resolve(root: directory.url, revision: "HEAD")
        try directory.write("A.swift", "unstaged secret")
        let entries = try await reader.changes(root: directory.url, baseCommitID: base, targetCommitID: target)
        #expect(entries.map(\.path) == ["A.swift", "Nested/B.swift", "binary.dat", "removed\n名.swift"])
        #expect(entries.map(\.change) == ["M", "M", "A", "D"])
        let nested = try await reader.changes(root: directory.url.appendingPathComponent("Nested"), baseCommitID: base, targetCommitID: target)
        #expect(nested.map(\.path) == ["B.swift"])
        let blob = try await reader.read(root: directory.url, commitID: target, relativePath: entries[0].path)
        #expect(blob.data == Data("struct New {}".utf8))
        #expect(blob.objectID == entries[0].targetObjectID)
        let textDiff = try await reader.difference(root: directory.url, baseCommitID: base, targetCommitID: target, relativePath: "A.swift")
        #expect(textDiff == .text("@@ -1,1 +1,1 @@\n-struct Old {}\n\\ No newline at end of file\n+struct New {}\n\\ No newline at end of file\n"))
        #expect(try await reader.difference(root: directory.url, baseCommitID: base, targetCommitID: target, relativePath: "binary.dat") == .binary)
        try directory.write(".gitattributes", "*.swift diff=sentinel\n")
        try await git(["config", "diff.sentinel.command", "touch EXECUTED"])
        try await git(["config", "diff.sentinel.textconv", "touch EXECUTED"])
        #expect(try await reader.difference(root: directory.url, baseCommitID: base, targetCommitID: target, relativePath: "removed\n名.swift") == .text("@@ -1,1 +0,0 @@\n-removed\n"))
        _ = try await reader.difference(root: directory.url, baseCommitID: base, targetCommitID: target, relativePath: "A.swift")
        #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("EXECUTED").path))
    }
}
