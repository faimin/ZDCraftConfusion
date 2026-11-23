import Foundation
import Testing
@testable import ConfutionCore

struct FlutterProjectTests {
    private let manifest = "name: fixture_app\nenvironment:\n  sdk: ^3.0.0\ndependencies:\n  flutter:\n    sdk: flutter\nflutter:\n  uses-material-design: true\n"

    @Test func canonicalManifestBuildsDartOnlyImmutableScope() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try manifest.write(to: directory.url.appendingPathComponent("pubspec.yaml"), atomically: true, encoding: .utf8)
        for folder in ["lib", "test", "ios", "example/lib", ".dart_tool", "lib/generated"] {
            try FileManager.default.createDirectory(at: directory.url.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for path in ["lib/main.dart", "test/main_test.dart", "ios/native.swift", "example/lib/main.dart", ".dart_tool/cache.dart", "lib/generated/code.dart", "lib/model.g.dart", "lib/model.freezed.dart"] {
            try Data("fixture".utf8).write(to: directory.url.appendingPathComponent(path))
        }
        let snapshot = try await ProjectScanner().scan(root: directory.url)
        let context = try FlutterProject.inspect(snapshot: snapshot)
        #expect(context.packageName == "fixture_app")
        #expect(context.snapshot.files.map(\.relativePath) == ["lib/main.dart", "test/main_test.dart"])
        #expect(context.manifestSHA256 == FileDigest.sha256(Data(manifest.utf8)))
        #expect(try context.manifestIsCurrent())
        try Data("changed".utf8).write(to: directory.url.appendingPathComponent("pubspec.yaml"))
        #expect(try !context.manifestIsCurrent())
    }

    @Test func ambiguousOrNonFlutterManifestsFailClosed() throws {
        for text in ["name: app\n", manifest + "name: second\n", manifest.replacingOccurrences(of: "sdk: flutter", with: "sdk: other"), manifest.replacingOccurrences(of: "name: fixture_app", with: "name: '../bad'"), "name: app\ndependencies: {flutter: {sdk: flutter}}\n", manifest + "other: &anchor x\n", manifest.replacingOccurrences(of: "flutter:\n  uses", with: "  http: [\nflutter:\n  uses"), manifest.replacingOccurrences(of: "flutter:\n  uses", with: "  http: ^1.0.0\n    path: somewhere\nflutter:\n  uses")] {
            #expect(throws: FlutterProjectError.self) { try FlutterProject.packageName(in: Data(text.utf8)) }
        }
        #expect(throws: FlutterProjectError.self) { try FlutterProject.packageName(in: Data(repeating: 65, count: 65_537)) }
    }

    @Test func manifestSymlinkIsRefused() async throws {
        let dir = try TestDirectory()
        defer { dir.remove() }
        let manifestURL = try dir.write("actual.yaml", manifest)
        try FileManager.default.createSymbolicLink(at: dir.url.appendingPathComponent("pubspec.yaml"), withDestinationURL: manifestURL)
        let snapshot = try await ProjectScanner().scan(root: dir.url)
        #expect(throws: (any Error).self) { try FlutterProject.inspect(snapshot: snapshot) }
    }
}
