import Foundation
import Testing
@testable import ConfutionCore

struct FlutterExecutionConsentTests {
    @Test func concurrentConfirmationsLaunchOnlyOneCommand() async throws {
        let directory = try TestDirectory(), runtime = try TestDirectory()
        defer { directory.remove(); runtime.remove() }
        try directory.write("pubspec.yaml", "name: fixture_app\ndependencies:\n  flutter:\n    sdk: flutter\n")
        try directory.write("lib/main.dart", "void main() {}\n")
        let project = try FlutterProject.inspect(snapshot: await ProjectScanner().scan(root: directory.url))
        let marker = runtime.url.appendingPathComponent("invocations")
        let release = runtime.url.appendingPathComponent("release")
        let executable = try runtime.write("fixture", """
        #!/bin/sh
        echo invoked >> '\(marker.path)'
        while [ ! -f '\(release.path)' ]; do /bin/sleep 0.01; done
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let gate = FlutterExecutionConsentGate(executable: executable)
        let approval = try await gate.prepare(project, checks: [.analyze])
        let first = Task { try await gate.confirm(id: approval.id, acknowledgesTrustedExecution: true) }
        defer {
            try? Data().write(to: release)
            first.cancel()
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while !FileManager.default.fileExists(atPath: marker.path) {
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(10))
        }
        let successes = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    do {
                        let result = try await gate.confirm(id: approval.id, acknowledgesTrustedExecution: true)
                        return result.analyze == .passed
                    } catch { return false }
                }
            }
            var count = 0
            for await succeeded in group { if succeeded { count += 1 } }
            return count
        }
        #expect(successes == 0)
        try Data().write(to: release)
        let result = try await first.value
        #expect(result.analyze == .passed)
        #expect(try String(contentsOf: marker, encoding: .utf8) == "invoked\n")
    }

    @Test func rootReplacementByAnalyzeBlocksTestEvenWithIdenticalBytes() async throws {
        let directory = try TestDirectory(), runtime = try TestDirectory()
        defer { directory.remove(); runtime.remove() }
        try directory.write("pubspec.yaml", "name: fixture_app\ndependencies:\n  flutter:\n    sdk: flutter\n")
        try directory.write("lib/main.dart", "void main() {}\n")
        let project = try FlutterProject.inspect(snapshot: await ProjectScanner().scan(root: directory.url))
        let marker = runtime.url.appendingPathComponent("test-invoked")
        let oldRoot = runtime.url.appendingPathComponent("old-root")
        let replaced = runtime.url.appendingPathComponent("replacement-completed")
        let executable = try runtime.write("fixture", """
        #!/bin/sh
        set -e
        if test "$1" = analyze; then
          /bin/mv '\(directory.url.path)' '\(oldRoot.path)'
          /bin/cp -R '\(oldRoot.path)' '\(directory.url.path)'
          /usr/bin/touch '\(replaced.path)'
        else
          /usr/bin/touch '\(marker.path)'
        fi
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let gate = FlutterExecutionConsentGate(executable: executable)
        let approval = try await gate.prepare(project, checks: [.analyze, .test])
        await #expect(throws: ProviderError.invalidConfiguration) {
            try await gate.confirm(id: approval.id, acknowledgesTrustedExecution: true)
        }
        #expect(FileManager.default.fileExists(atPath: oldRoot.path))
        #expect(FileManager.default.fileExists(atPath: replaced.path))
        #expect(try Data(contentsOf: directory.url.appendingPathComponent("lib/main.dart")) == Data("void main() {}\n".utf8))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func runtimeMutationByAnalyzeBlocksTestCommand() async throws {
        let directory = try TestDirectory(), runtime = try TestDirectory()
        defer { directory.remove(); runtime.remove() }
        try directory.write("pubspec.yaml", "name: fixture_app\ndependencies:\n  flutter:\n    sdk: flutter\n")
        try directory.write("lib/main.dart", "void main() {}\n")
        let project = try FlutterProject.inspect(snapshot: await ProjectScanner().scan(root: directory.url))
        let marker = runtime.url.appendingPathComponent("test-invoked")
        let executable = runtime.url.appendingPathComponent("fixture")
        try runtime.write("fixture", """
        #!/bin/sh
        if test "$1" = analyze; then
          echo '# changed runtime' >> '\(executable.path)'
        else
          touch '\(marker.path)'
        fi
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let gate = FlutterExecutionConsentGate(executable: executable)
        let consent = try await gate.prepare(project, checks: [.analyze, .test])
        await #expect(throws: (any Error).self) {
            try await gate.confirm(id: consent.id, acknowledgesTrustedExecution: true)
        }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func replacedProjectRootCannotReuseExecutionConsent() async throws {
        let directory = try TestDirectory(), runtime = try TestDirectory()
        defer { directory.remove(); runtime.remove() }
        let manifest = "name: fixture_app\ndependencies:\n  flutter:\n    sdk: flutter\n"
        try directory.write("pubspec.yaml", manifest)
        try directory.write("lib/main.dart", "void main() {}\n")
        let project = try FlutterProject.inspect(snapshot: await ProjectScanner().scan(root: directory.url))
        let executable = try runtime.write("fixture", "#!/bin/sh\nexit 0\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let gate = FlutterExecutionConsentGate(executable: executable)
        let consent = try await gate.prepare(project, checks: [.analyze])
        let moved = runtime.url.appendingPathComponent("old-root")
        try FileManager.default.moveItem(at: directory.url, to: moved)
        try FileManager.default.createDirectory(at: directory.url, withIntermediateDirectories: true)
        try directory.write("pubspec.yaml", manifest)
        try directory.write("lib/main.dart", "void main() {}\n")
        await #expect(throws: (any Error).self) {
            try await gate.confirm(id: consent.id, acknowledgesTrustedExecution: true)
        }
    }

    @Test func executionRequiresAcknowledgedSingleUseExactApproval() async throws {
        let directory = try TestDirectory(), runtime = try TestDirectory()
        defer { directory.remove(); runtime.remove() }
        try directory.write("pubspec.yaml", "name: fixture_app\ndependencies:\n  flutter:\n    sdk: flutter\n")
        try directory.write("lib/main.dart", "void main() {}\n")
        let project = try FlutterProject.inspect(snapshot: await ProjectScanner().scan(root: directory.url))
        let marker = runtime.url.appendingPathComponent("invoked")
        let executable = try runtime.write("fixture", "#!/bin/sh\ntouch '\(marker.path)'\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let gate = FlutterExecutionConsentGate(executable: executable)
        let first = try await gate.prepare(project, checks: [.analyze])
        #expect(first.root == project.snapshot.root)
        #expect(first.checks == [.analyze])
        #expect(first.manifestSHA256 == project.manifestSHA256)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        await #expect(throws: (any Error).self) { try await gate.confirm(id: first.id, acknowledgesTrustedExecution: false) }
        await #expect(throws: (any Error).self) { try await gate.confirm(id: first.id, acknowledgesTrustedExecution: true) }
        let second = try await gate.prepare(project, checks: [.analyze])
        let third = try await gate.prepare(project, checks: [.test])
        await gate.discard(id: second.id)
        await #expect(throws: (any Error).self) { try await gate.confirm(id: second.id, acknowledgesTrustedExecution: true) }
        let result = try await gate.confirm(id: third.id, acknowledgesTrustedExecution: true)
        #expect(result.test == .passed && result.analyze == .notRequested)
        #expect(FileManager.default.fileExists(atPath: marker.path))
        await #expect(throws: (any Error).self) { try await gate.confirm(id: third.id, acknowledgesTrustedExecution: true) }
        let fourth = try await gate.prepare(project, checks: [.analyze])
        await gate.discard(id: fourth.id)
        await #expect(throws: (any Error).self) { try await gate.confirm(id: fourth.id, acknowledgesTrustedExecution: true) }
    }

    @Test func changedRuntimeAndSourceRefuseBeforeExecution() async throws {
        let directory = try TestDirectory(), runtime = try TestDirectory()
        defer { directory.remove(); runtime.remove() }
        try directory.write("pubspec.yaml", "name: fixture_app\ndependencies:\n  flutter:\n    sdk: flutter\n")
        let source = try directory.write("lib/main.dart", "void main() {}\n")
        let project = try FlutterProject.inspect(snapshot: await ProjectScanner().scan(root: directory.url))
        let marker = runtime.url.appendingPathComponent("invoked")
        let executable = try runtime.write("fixture", "#!/bin/sh\ntouch '\(marker.path)'\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let gate = FlutterExecutionConsentGate(executable: executable)
        let approval = try await gate.prepare(project, checks: [.analyze])
        try Data("#!/bin/sh\nexit 99\n".utf8).write(to: executable)
        await #expect(throws: (any Error).self) { try await gate.confirm(id: approval.id, acknowledgesTrustedExecution: true) }
        let next = try await gate.prepare(project, checks: [.analyze])
        try Data("void main() { /* changed */ }\n".utf8).write(to: source)
        await #expect(throws: (any Error).self) { try await gate.confirm(id: next.id, acknowledgesTrustedExecution: true) }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        await #expect(throws: (any Error).self) { try await gate.prepare(project, checks: []) }
    }
}
