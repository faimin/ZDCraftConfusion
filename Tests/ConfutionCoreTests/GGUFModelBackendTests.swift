import Foundation
import Darwin
import Testing
@testable import ConfutionCore

struct GGUFModelBackendTests {
    private var helpResponse: String {
        "if [ \"$1\" = '--help' ]; then echo '--offline --single-turn --no-display-prompt --no-conversation --simple-io --color --model --file --n-predict --ctx-size'; exit 0; fi"
    }
    @Test func joinedCancellationRemovesPromptAndReapsRuntime() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let model = directory.url.appendingPathComponent("model.gguf")
        try Data([71, 71, 85, 70, 3, 0, 0, 0] + [UInt8](repeating: 0, count: 16)).write(to: model)
        let script = try directory.write("runtime", "#!/bin/sh\n\(helpResponse)\npwd > '\(directory.url.path)/cwd'\necho $$ > '\(directory.url.path)/pid'\nexec /bin/sleep 30\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let task = Task { try await GGUFModelBackend(model: model, executable: script).generateText(.init(modelID: model.path, systemPrompt: "s", input: "synthetic")) }
        defer { task.cancel() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        var pid: pid_t?
        while pid == nil {
            if let value = try? String(contentsOf: directory.url.appendingPathComponent("pid"), encoding: .utf8) {
                pid = pid_t(value.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            if pid == nil { try await Task.sleep(for: .milliseconds(10)) }
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(kill(try #require(pid), 0) == -1 && errno == ESRCH)
        let path = try String(contentsOf: directory.url.appendingPathComponent("cwd"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(!FileManager.default.fileExists(atPath: path))
    }
    @Test func runsExplicitRuntimeWithPrivatePromptAndNoShellInterpolation() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let model = directory.url.appendingPathComponent("model.gguf")
        try Data([71, 71, 85, 70, 3, 0, 0, 0] + [UInt8](repeating: 0, count: 16)).write(to: model)
        // The fixture requires the documented local-only flags and reads prompt
        // from the private file, not an argv source string.
        let script = try directory.write("runtime", """
        #!/bin/sh
        \(helpResponse)
        [ "$1" = '--offline' ] || exit 10
        shift
        [ "$1" = '--model' ] || exit 11
        shift 2
        [ "$1" = '--file' ] || exit 12
        cat "$2"
        pwd > '\(directory.url.path)/prompt-directory'
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let backend = GGUFModelBackend(model: model, executable: script)
        let models = try await backend.listModels()
        #expect(models.count == 1 && models[0].canGenerate == false)
        var text = ""
        var finished = false
        for try await event in backend.generate(.init(modelID: model.path, systemPrompt: "system", input: "synthetic $(touch NEVER)")) {
            if case .text(let value) = event { text += value }
            if event == .finished { finished = true }
        }
        #expect(text.contains("synthetic $(touch NEVER)"))
        #expect(finished)
        let temporary = try String(contentsOf: directory.url.appendingPathComponent("prompt-directory"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(!FileManager.default.fileExists(atPath: temporary))
        #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("NEVER").path))
    }

    @Test func mismatchedModelAndFailedRuntimeCannotFinish() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let model = directory.url.appendingPathComponent("model.gguf")
        try Data([71, 71, 85, 70, 3, 0, 0, 0] + [UInt8](repeating: 0, count: 16)).write(to: model)
        for id in ["wrong-model", model.path] {
            let backend = GGUFModelBackend(model: model, executable: URL(fileURLWithPath: "/usr/bin/false"))
            await #expect(throws: (any Error).self) {
                for try await event in backend.generate(.init(modelID: id, systemPrompt: "s", input: "fixture")) {
                    if event == .finished { Issue.record("Must not finish on failure") }
                }
            }
        }
    }
}
