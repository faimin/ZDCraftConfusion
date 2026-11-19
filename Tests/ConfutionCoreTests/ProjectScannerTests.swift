import Foundation
import Testing
@testable import ConfutionCore

struct ProjectScannerTests {
    @Test func skipsExternalDirectorySymlinks() async throws {
        let directory = try TestDirectory(), external = try TestDirectory()
        defer { directory.remove(); external.remove() }
        try external.write("Hidden.swift", "private source")
        try FileManager.default.createSymbolicLink(at: directory.url.appendingPathComponent("External"), withDestinationURL: external.url)
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        #expect(snapshot.files.isEmpty)
        #expect(snapshot.skippedPaths == ["External"])
    }
    @Test func excludesDependencies() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("App.swift", "abc")
        try directory.write("Pods/Dependency.swift", "ignore")
        try directory.write(".git/config", "ignore")
        let result = try await ProjectScanner().scan(root: directory.url, options: .init())
        #expect(result.files.map(\.relativePath) == ["App.swift"])
        #expect(result.files.first?.sha256 == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func skipsExternalSymlinks() async throws {
        let directory = try TestDirectory()
        let external = try TestDirectory()
        defer { directory.remove(); external.remove() }
        let target = try external.write("Outside.swift", "private")
        try FileManager.default.createSymbolicLink(at: directory.url.appendingPathComponent("Link.swift"), withDestinationURL: target)
        let result = try await ProjectScanner().scan(root: directory.url, options: .init())
        #expect(result.files.isEmpty)
        #expect(result.skippedPaths == ["Link.swift"])
    }

    @Test func unicodeAndSpacePathsRoundTrip() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("中文 folder/你好.swift", "let value = 1")
        let result = try await ProjectScanner().scan(root: directory.url, options: .init())
        #expect(result.files.map(\.relativePath) == ["中文 folder/你好.swift"])
    }

    @Test func oversizedFileIsReported() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("Big.swift", "12345")
        var options = ScanOptions()
        options.maxFileBytes = 4
        let boundedOptions = options
        await #expect(throws: (any Error).self) {
            _ = try await ProjectScanner().scan(root: directory.url, options: boundedOptions)
        }
    }

    @Test func cancelledScanThrowsCancellation() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ProjectScanner().scan(root: directory.url, options: .init())
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func fileCountLimitIsReported() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("A.swift", "a")
        try directory.write("B.swift", "b")
        var options = ScanOptions()
        options.maxFiles = 1
        let boundedOptions = options
        await #expect(throws: (any Error).self) {
            _ = try await ProjectScanner().scan(root: directory.url, options: boundedOptions)
        }
    }
}
