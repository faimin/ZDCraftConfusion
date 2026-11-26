import Foundation
import Testing
@testable import ConfutionCore

struct FlutterProjectValidationTests {
    @Test func invalidCandidateOverlaysNeverInvokeRuntime() async throws {
        let directory = try TestDirectory(), runtime = try TestDirectory()
        defer { directory.remove(); runtime.remove() }
        try directory.write("pubspec.yaml", "name: fixture_app\ndependencies:\n  flutter:\n    sdk: flutter\n")
        try directory.write("lib/main.dart", "void main() {}\n")
        let project = try FlutterProject.inspect(snapshot: await ProjectScanner().scan(root: directory.url))
        let marker = runtime.url.appendingPathComponent("invoked")
        let executable = try runtime.write("fixture", "#!/bin/sh\ntouch '\(marker.path)'\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let hash = try #require(project.snapshot.files.first).sha256
        let invalid: [(String, String, Data)] = [
            ("lib/main.dart", "wrong", Data("void main() {}".utf8)),
            ("lib/missing.dart", hash, Data("void main() {}".utf8)),
            ("pubspec.yaml", project.manifestSHA256, Data("name: changed".utf8)),
            ("../main.dart", hash, Data("void main() {}".utf8)),
            ("lib/main.dart", hash, Data([0xff])),
            ("lib/main.dart", hash, Data("\0".utf8)),
            ("lib/main.dart", hash, Data(" \n".utf8)),
            ("lib/main.dart", hash, Data(repeating: 65, count: 1_048_577))
        ]
        for (path, expected, bytes) in invalid {
            let candidate = RefactorCandidate(replacement: .init(relativePath: path, expectedOriginalSHA256: expected, replacement: bytes),
                provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "fixture"))
            await #expect(throws: (any Error).self) {
                try await FlutterProjectValidator(executable: executable).validate(project, checks: [.analyze], candidates: [candidate])
            }
        }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        let unselected = try await FlutterProjectValidator(executable: executable).validate(project, checks: [])
        #expect(unselected.analyze == .notRequested && unselected.test == .notRequested)
        #expect(unselected.originalSHA256ByPath == unselected.effectiveSHA256ByPath)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        let missing = try await FlutterProjectValidator(executable: runtime.url.appendingPathComponent("missing")).validate(project, checks: [.test])
        #expect(missing.analyze == .notRequested && missing.test == .unavailable)
    }

    @Test func candidateOverlayIsCheckedPrivatelyAndBoundToResult() async throws {
        let directory = try TestDirectory(), runtime = try TestDirectory()
        defer { directory.remove(); runtime.remove() }
        try directory.write("pubspec.yaml", "name: fixture_app\ndependencies:\n  flutter:\n    sdk: flutter\n")
        let original = "void main() {}\n"
        let source = try directory.write("lib/main.dart", original)
        let project = try FlutterProject.inspect(snapshot: await ProjectScanner().scan(root: directory.url))
        let bytes = Data("void main() { /* candidate */ }\n".utf8)
        let candidate = RefactorCandidate(replacement: .init(relativePath: "lib/main.dart", expectedOriginalSHA256: FileDigest.sha256(Data(original.utf8)), replacement: bytes),
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "fixture"))
        let executable = try runtime.write("fixture", "#!/bin/sh\ngrep -q candidate lib/main.dart || exit 1\nif test \"$1\" = analyze; then echo changed > lib/main.dart; fi\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let result = try await FlutterProjectValidator(executable: executable).validate(project, checks: [.analyze], candidates: [candidate])
        #expect(result.analyze == .passed)
        #expect(result.test == .notRequested)
        #expect(result.manifestSHA256 == project.manifestSHA256)
        #expect(result.originalSHA256ByPath["lib/main.dart"] == candidate.replacement.expectedOriginalSHA256)
        #expect(result.effectiveSHA256ByPath["lib/main.dart"] == FileDigest.sha256(bytes))
        #expect(try String(contentsOf: source, encoding: .utf8) == original)
        let both = try await FlutterProjectValidator(executable: executable).validate(project, checks: [.analyze, .test], candidates: [candidate])
        #expect(both.analyze == .passed && both.test == .passed)
        #expect(both.effectiveSHA256ByPath == result.effectiveSHA256ByPath)
        await #expect(throws: (any Error).self) {
            try await FlutterProjectValidator(executable: executable).validate(project, checks: [.analyze], candidates: [candidate, candidate])
        }
    }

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
