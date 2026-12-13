import Foundation
import Testing
@testable import ConfutionApp

private struct StartFixture {
    let directory: URL
    let project: URL
    let executable: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("refactor-start-\(UUID())")
        project = directory.appendingPathComponent("project")
        executable = directory.appendingPathComponent("fixture-agent")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try "int result(void) { return 1; }\n".write(to: project.appendingPathComponent("Feature.m"), atomically: true, encoding: .utf8)
        try """
        #!/bin/sh
        test "$1" = exec || exit 31
        printf 'int result(void) { return 2; }\\n' > Feature.m
        printf '%s\\n' '{"type":"item.completed","item":{"type":"agent_message","text":"fixture finished"}}'
        """.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    }

    @MainActor func configure(_ state: AppState) {
        let config = APIConfig(name: "Fixture local", provider: "本机智能体", agentName: "Fixture")
        state.apiConfigs = [config]
        state.activeConfigID = config.id
        state.agents = [DetectedAgent(name: "Fixture", cliPath: executable.path, adapterPath: nil, acpArguments: [], execKind: "codex")]
        state.projectPath = project.path
        state.blacklistRules = []
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}

@MainActor @Test(.timeLimit(.minutes(1)), arguments: ["codex", "claude", "acp"])
func agentReturnedSourceIsAcceptedWithoutAnyFileEditing(kind: String) async throws {
    let fixture = try StartFixture()
    defer { fixture.remove() }
    let source = "```objective-c\nint result(void) { return 42; }\n```"
    let event: JSONValue = kind == "codex"
        ? .object(["type": .string("item.completed"), "item": .object(["type": .string("agent_message"), "text": .string(source)])])
        : .object(["type": .string("result"), "is_error": .bool(false), "result": .string(source)])
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    fixture.configure(state)
    if kind == "acp" {
        try writeACPResultFixture(to: fixture.executable, source: source, stopReason: "end_turn")
        state.agents = [DetectedAgent(name: "Fixture", cliPath: nil, adapterPath: fixture.executable.path, acpArguments: [], execKind: nil)]
    } else {
        let json = String(data: event.serialized(), encoding: .utf8)!
        try "#!/bin/sh\nprintf '%s\\n' '\(json)'\n".write(to: fixture.executable, atomically: true, encoding: .utf8)
        state.agents = [DetectedAgent(name: "Fixture", cliPath: fixture.executable.path, adapterPath: nil, acpArguments: [], execKind: kind)]
    }
    state.startRefactor(source: "full")
    try await finishRun(state)
    #expect(state.candidates[fixture.project.appendingPathComponent("Feature.m").path]?.contains("return 42") == true)
    #expect(try String(contentsOf: fixture.project.appendingPathComponent("Feature.m"), encoding: .utf8).contains("return 1"))
}

@MainActor @Test(.timeLimit(.minutes(1)), arguments: ["codex", "claude", "aider", "acp"])
func unchangedAgentSourceIsNotReportedAsSuccessfulRefactor(kind: String) async throws {
    let fixture = try StartFixture()
    defer { fixture.remove() }
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    fixture.configure(state)
    if kind == "acp" {
        try writeACPResultFixture(to: fixture.executable, source: "Finished", stopReason: "end_turn")
        state.agents = [DetectedAgent(name: "Fixture", cliPath: nil, adapterPath: fixture.executable.path, acpArguments: [], execKind: nil)]
    } else {
        try "#!/bin/sh\nprintf 'tool patch failed\\n' >&2\nexit 0\n".write(to: fixture.executable, atomically: true, encoding: .utf8)
        state.agents = [DetectedAgent(name: "Fixture", cliPath: fixture.executable.path, adapterPath: nil, acpArguments: [], execKind: kind)]
    }
    state.startRefactor(source: "full")
    try await finishRun(state)
    #expect(state.candidates.isEmpty)
    #expect(state.failedFiles == ["Feature.m"])
    #expect(state.executionOutput.contains("未返回有效修改"))
}

@MainActor @Test(.timeLimit(.minutes(1)), arguments: ["codex", "claude", "acp"])
func failedAgentTurnRejectsEvenAPartiallyEditedFile(kind: String) async throws {
    let fixture = try StartFixture()
    defer { fixture.remove() }
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    fixture.configure(state)
    if kind == "acp" {
        try writeACPResultFixture(to: fixture.executable, source: "", stopReason: "max_tokens", edit: true)
        state.agents = [DetectedAgent(name: "Fixture", cliPath: nil, adapterPath: fixture.executable.path, acpArguments: [], execKind: nil)]
    } else {
        let json = kind == "codex"
            ? #"{"type":"turn.failed","error":{"message":"fixture turn failed"}}"#
            : #"{"type":"result","is_error":true,"subtype":"error_max_turns","result":"fixture turn failed"}"#
        try """
        #!/bin/sh
        printf 'int result(void) { return 9; }\\n' > Feature.m
        printf '%s\\n' '\(json)'
        """.write(to: fixture.executable, atomically: true, encoding: .utf8)
        state.agents = [DetectedAgent(name: "Fixture", cliPath: fixture.executable.path, adapterPath: nil, acpArguments: [], execKind: kind)]
    }
    state.startRefactor(source: "full")
    try await finishRun(state)
    #expect(state.candidates.isEmpty)
    #expect(state.failedFiles == ["Feature.m"])
    #expect(state.executionOutput.contains(kind == "acp" ? "max_tokens" : "fixture turn failed"))
}

private func writeACPResultFixture(to executable: URL, source: String, stopReason: String, edit: Bool = false) throws {
    let python = ProcessRunner.which("python3") ?? "/usr/bin/python3"
    let sourceJSON = String(data: JSONValue.string(source).serialized(), encoding: .utf8)!
    try """
    #!\(python)
    import json, sys
    def send(value): print(json.dumps(value), flush=True)
    for line in sys.stdin:
        request = json.loads(line)
        method = request.get("method")
        if "id" not in request: continue
        result = {}
        if method == "session/new": result = {"sessionId":"fixture"}
        if method == "session/prompt":
            if \(edit ? "True" : "False"):
                with open("Feature.m", "w") as f: f.write("int result(void) { return 9; }\\n")
            send({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fixture","update":{"sessionUpdate":"agent_thought_chunk","content":{"text":"```objective-c\\nint poison;\\n```"}}}})
            send({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"fixture","update":{"sessionUpdate":"agent_message_chunk","content":{"text":\(sourceJSON)}}}})
            result = {"stopReason":"\(stopReason)"}
        send({"jsonrpc":"2.0","id":request["id"],"result":result})
    """.write(to: executable, atomically: true, encoding: .utf8)
}

@MainActor @Test(.timeLimit(.minutes(1)), arguments: [true, false])
func splitAgentFilePreservesUnchangedProtectedDeclaration(changePrivate: Bool) async throws {
    let fixture = try StartFixture()
    defer { fixture.remove() }
    let source = "@implementation Feature\n- (int)protectedValue { return 1; }\n- (int)privateValue { return 2; }\n@end\n"
    let file = fixture.project.appendingPathComponent("Feature.m")
    try source.write(to: file, atomically: true, encoding: .utf8)
    let python = ProcessRunner.which("python3") ?? "/usr/bin/python3"
    try """
    #!\(python)
    import json, sys
    prompt = sys.stdin.read()
    code = prompt.rsplit('```objective-c\\n', 1)[1].rsplit('\\n```', 1)[0]
    if \(changePrivate ? "True" : "False"): code = code.replace('return 2', 'return 42')
    print(json.dumps({"type":"item.completed","item":{"type":"agent_message","text":"```objective-c\\n" + code + "\\n```"}}))
    """.write(to: fixture.executable, atomically: true, encoding: .utf8)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    fixture.configure(state)
    state.apiConfigs[0].maxInputTokens = 20
    state.startRefactor(source: "full")
    try await finishRun(state)
    #expect(state.executionOutput.contains("按声明拆为2个代码块"))
    if changePrivate {
        #expect(state.candidates[file.path]?.contains("protectedValue { return 1;") == true)
        #expect(state.candidates[file.path]?.contains("privateValue { return 42;") == true)
        #expect(state.failedFiles.isEmpty)
    } else {
        #expect(state.candidates.isEmpty)
        #expect(state.failedFiles == ["Feature.m"])
    }
    #expect(try String(contentsOf: file, encoding: .utf8) == source)
}

@MainActor private func finishRun(_ state: AppState) async throws {
    try await waitForRefactorTest(state) { !state.isRunning }
}

@MainActor @Test(.timeLimit(.minutes(1))) func restoredProjectStartsAgentWithoutManualRescan() async throws {
    let fixture = try StartFixture()
    defer { fixture.remove() }
    let store = MemoryConfigurationStorage()
    let original = AppState(detectAgents: false, configurationStore: store)
    fixture.configure(original)
    original.saveConfiguration()
    let state = AppState(detectAgents: false, configurationStore: store)
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    state.agents = original.agents
    #expect(state.scannedFiles.isEmpty)
    state.startRefactor(source: "full")
    #expect(state.isRunning, "Start must enter preparation even without cached scan results")
    try await finishRun(state)
    let file = fixture.project.appendingPathComponent("Feature.m")
    #expect(state.candidates[file.path]?.contains("return 2") == true)
    #expect(state.executionOutput.contains("Fixture local"))
    #expect(state.executionOutput.contains("Feature.m"))
    #expect(try String(contentsOf: file, encoding: .utf8).contains("return 1"))
}

@MainActor @Test(.timeLimit(.minutes(1))) func startRechecksRootAndBlacklistInsteadOfUsingStaleScan() async throws {
    let fixture = try StartFixture()
    defer { fixture.remove() }
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    fixture.configure(state)
    state.scannedFiles = [SourceFileRef(relativePath: "Gone.m", absolutePath: "/stale/Gone.m", size: 0)]
    state.blacklistRules = ["Feature.m"]
    state.startRefactor(source: "full")
    try await finishRun(state)
    #expect(state.candidates.isEmpty)
    #expect(state.failedFiles.isEmpty)
    #expect(state.scannedFiles.isEmpty)
    #expect(state.executionOutput.contains("黑名单"))
    #expect(state.currentStatusText.contains("未开始"))
}

@MainActor @Test func missingDirectoryShowsReasonInExecutionPanel() {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    state.startRefactor(source: "full")
    #expect(!state.isRunning)
    #expect(state.executionOutput.contains("目录"))
    #expect(state.currentStatusText.contains("未开始"))
}

@MainActor @Test(.timeLimit(.minutes(1))) func stoppingDuringStartupDoesNotLaunchAgent() async throws {
    let fixture = try StartFixture()
    defer { fixture.remove() }
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    fixture.configure(state)
    state.startRefactor(source: "full")
    state.stopRun()
    #expect(state.isRunning, "Cleanup must finish before enabling Start again")
    try await finishRun(state)
    #expect(state.candidates.isEmpty)
    #expect(state.currentStatusText == "当前状态：已停止")
    #expect(!state.executionOutput.contains("直连"))
}

@MainActor @Test(.timeLimit(.minutes(1))) func selectedAgentFailureIsVisibleAndNeverFallsBackToCloud() async throws {
    let fixture = try StartFixture()
    defer { fixture.remove() }
    try "#!/bin/sh\nprintf 'fixture login required\\n' >&2\nexit 7\n".write(to: fixture.executable, atomically: true, encoding: .utf8)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    fixture.configure(state)
    state.apiConfigs.append(APIConfig(name: "Unused cloud", provider: "OpenAI"))
    state.startRefactor(source: "full")
    try await finishRun(state)
    #expect(state.candidates.isEmpty)
    #expect(state.failedFiles == ["Feature.m"])
    #expect(state.executionOutput.contains("login required"))
    #expect(state.executionOutput.contains("退出码 7"))
    #expect(!state.executionOutput.contains("Unused cloud"))
    #expect(state.currentStatusText.contains("全部失败"))
}

@MainActor @Test(.timeLimit(.minutes(1))) func startUsesSnapshotModelEffortAndFullAccessFlags() async throws {
    let fixture = try StartFixture()
    defer { fixture.remove() }
    let argumentsFile = fixture.directory.appendingPathComponent("launch.txt")
    try """
    #!/bin/sh
    printf '%s\\n' "$@" > '\(argumentsFile.path)'
    printf 'int result(void) { return 2; }\\n' > Feature.m
    """.write(to: fixture.executable, atomically: true, encoding: .utf8)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture tests generation without a build system.
    fixture.configure(state)
    state.apiConfigs[0].model = "fixture model"
    state.apiConfigs[0].agentEffort = "high"
    state.startRefactor(source: "full")
    state.apiConfigs[0].model = "later edit"
    state.apiConfigs[0].agentEffort = "low"
    try await finishRun(state)
    let arguments = try String(contentsOf: argumentsFile, encoding: .utf8)
    #expect(arguments.contains("--model\nfixture model\n"))
    #expect(arguments.contains("model_reasoning_effort=\"high\""))
    #expect(arguments.contains("approval_policy=\"never\""))
    #expect(arguments.contains("--dangerously-bypass-approvals-and-sandbox"))
    #expect(!arguments.contains("later edit"))
    #expect(state.candidates.count == 1)
}
