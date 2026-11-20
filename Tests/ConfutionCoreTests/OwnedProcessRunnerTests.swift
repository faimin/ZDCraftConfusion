import Foundation
import Darwin
import Testing
@testable import ConfutionCore

struct OwnedProcessRunnerTests {
    @Test func readinessProbeTreatsEmptyPIDFileAsNotReady() throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("child.pid", "")
        #expect(throws: (any Error).self) { _ = try childPID(directory.url) }
        try directory.write("child.pid", "123\n")
        #expect(try childPID(directory.url) == 123)
    }
    @Test func preservesArgumentsDirectoryAndExitCode() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let script = try directory.write("fixture", "#!/bin/sh\nprintf '%s\\n' \"$PWD\" \"$1\"\nexit 7\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let result = try await OwnedProcessRunner.run(executable: script, arguments: ["space\n名;not-shell"], directory: directory.url)
        #expect(result.exitCode == 7)
        let lines = try #require(String(data: result.output, encoding: .utf8)).split(separator: "\n")
        let actual = try FileManager.default.attributesOfItem(atPath: String(lines[0]))
        let expected = try FileManager.default.attributesOfItem(atPath: directory.url.path)
        #expect(actual[.systemFileNumber] as? UInt64 == expected[.systemFileNumber] as? UInt64)
        #expect(Array(lines.dropFirst()) == ["space", "名;not-shell"])
    }

    @Test func outputLimitKillsAndReapsChild() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let script = try directory.write("noisy", "#!/bin/sh\necho $$ > child.pid\nwhile :; do printf 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx'; done\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        await #expect(throws: OwnedProcessError.outputLimit) {
            _ = try await OwnedProcessRunner.run(executable: script, arguments: [], directory: directory.url, maxOutputBytes: 128)
        }
        let pid = try childPID(directory.url)
        #expect(kill(pid, 0) == -1 && errno == ESRCH)
        var status: Int32 = 0
        #expect(waitpid(pid, &status, WNOHANG) == -1 && errno == ECHILD)
    }

    @Test func timeoutKillsAndReapsChild() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let script = try directory.write("slow", "#!/bin/sh\necho $$ > child.pid\nexec /bin/sleep 30\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        await #expect(throws: OwnedProcessError.timedOut) {
            _ = try await OwnedProcessRunner.run(executable: script, arguments: [], directory: directory.url, timeout: .seconds(2))
        }
        #expect(kill(try childPID(directory.url), 0) == -1 && errno == ESRCH)
    }

    @Test func cancellationReapsStartedChild() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let script = try directory.write("slow", "#!/bin/sh\necho $$ > child.pid\nexec /bin/sleep 30\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let task = Task { try await OwnedProcessRunner.run(executable: script, arguments: [], directory: directory.url) }
        defer { task.cancel() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while (try? childPID(directory.url)) == nil {
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(10))
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(kill(try childPID(directory.url), 0) == -1 && errno == ESRCH)
    }

    @Test func preCancellationAndMissingExecutableDoNotLaunch() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/bin/echo"), arguments: ["unused"], directory: URL(fileURLWithPath: "/"))
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        await #expect(throws: OwnedProcessError.self) {
            _ = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/nonexistent/confution"), arguments: [], directory: URL(fileURLWithPath: "/"))
        }
    }

    private func childPID(_ directory: URL) throws -> pid_t {
        let text = try String(contentsOf: directory.appendingPathComponent("child.pid"), encoding: .utf8)
        // Shell redirection creates the file before echo writes its bytes.
        // Readiness polling must throw without recording a Swift Testing issue.
        guard let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return pid
    }
}
