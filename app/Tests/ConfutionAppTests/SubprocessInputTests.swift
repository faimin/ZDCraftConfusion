import Foundation
import Synchronization
import Testing
@testable import ConfutionApp

@Test(.timeLimit(.minutes(1)), arguments: [0, 6])
func earlyToolExitDoesNotTerminateApplicationWhileSendingInput(startupDelay: Int) async {
    let result = await ProcessRunner.run(executable: "/bin/sh",
        arguments: ["-c", "/bin/sleep \(startupDelay); exit 7"], stdinData: Data(repeating: 65, count: 2 * 1_024 * 1_024),
        timeoutSeconds: 30)
    #expect(result.status == 7)
}

@Test(.timeLimit(.minutes(1)), arguments: [0, 6])
func streamingToolDoesNotRetainDuplicateTranscript(startupDelay: Int) async {
    let lines = Mutex<[String]>([])
    let diagnostics = Mutex<[String]>([])
    let result = await ManagedSubprocess.run(executable: "/bin/sh",
        arguments: ["-c", "/bin/sleep \(startupDelay); printf 'first\\nsecond\\n'; printf 'diagnostic\\n' >&2"],
        workingDirectory: nil, environment: nil, stdinData: nil, timeoutSeconds: 0,
        retainOutput: false,
        onStdoutLine: { line in lines.withLock { $0.append(line) } },
        onStderrLine: { line in diagnostics.withLock { $0.append(line) } })
    #expect(result.status == 0)
    #expect(result.stdout.isEmpty && result.stderr.isEmpty)
    #expect(lines.withLock { $0 } == ["first", "second"])
    #expect(diagnostics.withLock { $0 } == ["diagnostic"])
}
