import Foundation
import Synchronization
import Testing
@testable import ConfutionApp

@Test func earlyToolExitDoesNotTerminateApplicationWhileSendingInput() async {
    let result = await ProcessRunner.run(executable: "/bin/sh",
        arguments: ["-c", "exit 7"], stdinData: Data(repeating: 65, count: 2 * 1_024 * 1_024),
        timeoutSeconds: 5)
    #expect(result.status == 7)
}

@Test func streamingToolDoesNotRetainDuplicateTranscript() async {
    let lines = Mutex<[String]>([])
    let result = await ManagedSubprocess.run(executable: "/bin/sh",
        arguments: ["-c", "printf 'first\\nsecond\\n'; printf 'diagnostic\\n' >&2"],
        workingDirectory: nil, environment: nil, stdinData: nil, timeoutSeconds: 5,
        retainOutput: false, onStdoutLine: { line in lines.withLock { $0.append(line) } })
    #expect(result.status == 0)
    #expect(result.stdout.isEmpty && result.stderr.isEmpty)
    #expect(lines.withLock { $0 } == ["first", "second"])
}
