import Foundation
import Testing
@testable import ConfutionCore

struct GitAttributePolicyTests {
    @Test func fixedCommitAttributesDoNotUseNewIndexRules() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try await git(["init", "-q"], root: directory.url)
        try directory.write("A.swift", "struct A {}")
        try directory.write(".gitattributes", "*.swift filter=historic\n")
        try await git(["add", "--", "."], root: directory.url)
        try await git(["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture"], root: directory.url)
        let reader = GitCommitReader()
        let commit = try await reader.resolve(root: directory.url, revision: "HEAD")
        try directory.write(".gitattributes", "*.swift filter=current\n")
        try await git(["add", "--", ".gitattributes"], root: directory.url)
        try await git(["config", "filter.historic.clean", "touch EXECUTED; cat"], root: directory.url)
        #expect(try await reader.attributes(root: directory.url, commitID: commit, relativePath: "A.swift").filter == "historic")
        #expect(try await GitIndexReader().attributes(projectRoot: directory.url, relativePath: "A.swift").filter == "current")
        #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("EXECUTED").path))
    }
    private func git(_ arguments: [String], root: URL) async throws {
        let result = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/git"),
            arguments: arguments, directory: root,
            environment: ["PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"])
        #expect(result.exitCode == 0)
    }

    @Test func indexedAttributesIgnoreWorktreeAndNeverExecuteFilter() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try await git(["init", "-q"], root: directory.url)
        try directory.write("Sources/A.swift", "struct A {}")
        try directory.write(".gitattributes", "*.swift filter=probe working-tree-encoding=UTF-8 eol=crlf\n")
        try await git(["add", "--", "."], root: directory.url)
        try await git(["config", "filter.probe.clean", "touch EXECUTED; cat"], root: directory.url)
        try directory.write(".gitattributes", "*.swift -filter -working-tree-encoding eol=lf\n")
        let report = try await GitIndexReader().attributes(projectRoot: directory.url.appendingPathComponent("Sources"), relativePath: "A.swift")
        #expect(report.filter == "probe")
        #expect(report.workingTreeEncoding == "UTF-8")
        #expect(report.endOfLine == "crlf")
        #expect(report.requiresConversionReview)
        #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("EXECUTED").path))
    }

    @Test func unspecifiedAndExplicitlyUnsetFiltersAreNotDrivers() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try await git(["init", "-q"], root: directory.url)
        try directory.write("A.swift", "struct A {}")
        try await git(["add", "--", "."], root: directory.url)
        let reader = GitIndexReader()
        #expect(try await reader.attributes(projectRoot: directory.url, relativePath: "A.swift").filter == "unspecified")
        try directory.write(".gitattributes", "*.swift -filter -working-tree-encoding\n")
        try await git(["add", "--", ".gitattributes"], root: directory.url)
        #expect(try await reader.attributes(projectRoot: directory.url, relativePath: "A.swift").requiresConversionReview == false)
    }
}
