import Foundation
import Darwin
import Testing
@testable import ConfutionCore

struct OwnedProcessGroupTests {
    @Test func groupSignalFailuresCannotBeReportedAsSuccessfulCleanup() throws {
        #expect(throws: OwnedProcessError.ioFailure) { try OwnedProcessRunner.checkGroupSignal(result: -1, error: EPERM) }
        #expect(throws: OwnedProcessError.ioFailure) { try OwnedProcessRunner.checkGroupSignal(result: -1, error: EINVAL) }
        try OwnedProcessRunner.checkGroupSignal(result: -1, error: ESRCH)
        try OwnedProcessRunner.checkGroupSignal(result: 0, error: 0)
    }
    @Test func exitedLeaderCannotLeaveDescendantHoldingOutput() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let script = try directory.write("fixture", "#!/bin/sh\n/bin/sleep 30 &\necho ready\nexit 7\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let result = try await OwnedProcessRunner.run(executable: script, arguments: [], directory: directory.url,
            timeout: .seconds(3), isolateProcessGroup: true)
        #expect(result.exitCode == 7)
        #expect(result.output == Data("ready\n".utf8))
    }

    @Test func timeoutAndOutputLimitStopGroupDescendantWrites() async throws {
        for noisy in [false, true] {
            let directory = try TestDirectory()
            defer { directory.remove() }
            // The descendant may write only after the runner has returned and the test releases it.
            // Timeouts are observed at cooperative polling points, so a starved executor can delay
            // cleanup well past any fixed sleep (reproduced: 200 ms timeout cleaned up after ~3 s).
            let script = try directory.write("fixture", """
            #!/bin/sh
            (while [ ! -f release ]; do /bin/sleep 0.01; done; echo survived > escaped) &
            \(noisy ? "while :; do echo xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx; done" : "wait")
            """)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            await #expect(throws: noisy ? OwnedProcessError.outputLimit : OwnedProcessError.timedOut) {
                try await OwnedProcessRunner.run(executable: script, arguments: [], directory: directory.url,
                    maxOutputBytes: 128, timeout: noisy ? .seconds(5) : .milliseconds(200), isolateProcessGroup: true)
            }
            try directory.write("release", "release\n")
            try await Task.sleep(for: .milliseconds(1200))
            #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("escaped").path))
        }
    }

    @Test func cancellationStopsGroupDescendantWrites() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let script = try directory.write("fixture", """
        #!/bin/sh
        (
            echo ready > ready
            while [ ! -f release ]; do /bin/sleep 0.01; done
            echo survived > escaped
        ) &
        wait
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let task = Task { try await OwnedProcessRunner.run(executable: script, arguments: [], directory: directory.url,
            timeout: .seconds(5), isolateProcessGroup: true) }
        defer { task.cancel() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("ready").path) {
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(10))
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        // Only permit the descendant's write after cancellation has completed.
        // Startup/scheduling delays can no longer produce a pre-cancel marker.
        try directory.write("release", "release\n")
        try await Task.sleep(for: .milliseconds(1200))
        #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("escaped").path))
    }
}
