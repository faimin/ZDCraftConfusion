import Foundation
import Testing
@testable import ConfutionCore

struct FlutterProjectValidationTests {
    @Test func duplicateDestinationPathsAreRejectedBeforeRuntime() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("pubspec.yaml", "name: fixture_app\ndependencies:\n  flutter:\n    sdk: flutter\n")
        try directory.write("lib/main.dart", "void main() {}\n")
        let snapshot = try await ProjectScanner().scan(root: directory.url)
        let duplicated = ProjectSnapshot(root: snapshot.root, files: snapshot.files + snapshot.files, skippedPaths: [])
        let project = try FlutterProject.inspect(snapshot: duplicated)
        await #expect(throws: (any Error).self) {
            try await FlutterProjectValidator(executable: URL(fileURLWithPath: "/missing/flutter")).validate(project, checks: [.analyze])
        }
    }

    @Test func trustedSyntheticRuntimeSeesPrivateCopyAndNoPubArguments() async throws {
        let directory = try TestDirectory(), runtime = try TestDirectory()
        defer { directory.remove(); runtime.remove() }
        try directory.write("pubspec.yaml", "name: fixture_app\ndependencies:\n  flutter:\n    sdk: flutter\n")
        let source = try directory.write("lib/nested/main.dart", "void main() {}\n")
        let project = try FlutterProject.inspect(snapshot: await ProjectScanner().scan(root: directory.url))
        let executable = try runtime.write("fixture", """
        #!/bin/sh
        test "$2" = "--no-pub" || exit 3
        test -f lib/nested/main.dart || exit 4
        test -f pubspec.yaml || exit 5
        test "$(cd "$HOME" && pwd -P)" = "$(pwd -P)" || exit 6
        test "$PUB_CACHE" = "$HOME/pub-cache" || exit 7
        if test "$1" = analyze; then
          echo modified > lib/nested/main.dart
          echo modified > pubspec.yaml
          exit 0
        fi
        grep -q 'void main()' lib/nested/main.dart || exit 8
        grep -q 'name: fixture_app' pubspec.yaml || exit 9
        exit 0
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let result = try await FlutterProjectValidator(executable: executable).validate(project, checks: [.analyze, .test])
        #expect(result.analyze == .passed)
        #expect(result.test == .passed)
        #expect(try String(contentsOf: source, encoding: .utf8) == "void main() {}\n")
    }

    @Test func changedSnapshotFileBlocksPrivateValidationBeforeRuntime() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("pubspec.yaml", "name: fixture_app\ndependencies:\n  flutter:\n    sdk: flutter\n")
        let source = try directory.write("lib/main.dart", "void main() {}\n")
        let snapshot = try await ProjectScanner().scan(root: directory.url)
        let project = try FlutterProject.inspect(snapshot: snapshot)
        try Data("void main() { print('changed'); }\n".utf8).write(to: source)
        let validator = FlutterProjectValidator(executable: URL(fileURLWithPath: "/definitely/missing/flutter"))
        do {
            _ = try await validator.validate(project, checks: [.analyze])
            Issue.record("Changed snapshot must block validation")
        } catch ChangeError.conflict(let path) {
            #expect(path == "lib/main.dart")
        }
    }

    @Test func unavailableFlutterRuntimeIsReportedWithoutTouchingProject() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let manifest = "name: fixture_app\ndependencies:\n  flutter:\n    sdk: flutter\n"
        try directory.write("pubspec.yaml", manifest)
        try directory.write("lib/main.dart", "void main() {}\n")
        let snapshot = try await ProjectScanner().scan(root: directory.url)
        let project = try FlutterProject.inspect(snapshot: snapshot)
        let before = try Data(contentsOf: directory.url.appendingPathComponent("pubspec.yaml"))
        let validator = FlutterProjectValidator(executable: URL(fileURLWithPath: "/definitely/missing/flutter"))
        let result = try await validator.validate(project, checks: [.analyze, .test])
        #expect(result.analyze == .unavailable)
        #expect(result.test == .unavailable)
        #expect(try Data(contentsOf: directory.url.appendingPathComponent("pubspec.yaml")) == before)
        #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent(".dart_tool").path))
    }
}
