import Foundation
import Testing
@testable import ConfutionApp

@MainActor private func finishRun(_ state: AppState) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(15))
    while state.isRunning && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!state.isRunning, "Run must finish including cancellation cleanup")
    if state.isRunning { state.stopRun() }
}

private struct ParallelAgentFixture {
    let root: URL
    let project: URL
    let executable: URL

    init(kind: String, waitsForStop: Bool = false, permission: Bool = false) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("parallel-agent-\(UUID())")
        project = root.appendingPathComponent("project")
        executable = root.appendingPathComponent("fixture-agent")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        for index in 0..<4 {
            try "int result\(index)(void) { return 1; }\n".write(to: project.appendingPathComponent("Feature\(index).m"), atomically: true, encoding: .utf8)
        }
        let python = ProcessRunner.which("python3") ?? "/usr/bin/python3"
        try """
        #!\(python)
        import os, sys, json, time, fcntl, glob
        root = os.path.dirname(os.path.abspath(__file__))
        def send(value): print(json.dumps(value), flush=True)
        def update(delta):
            with open(root + '/counts.lock', 'a+') as f:
                fcntl.flock(f, fcntl.LOCK_EX)
                try:
                    with open(root + '/counts.json') as data: s = json.load(data)
                except FileNotFoundError:
                    s = {'active':0, 'peak':0, 'started':0, 'workspaces':[]}
                s['active'] += delta
                if delta > 0:
                    s['started'] += 1
                    s['workspaces'].append(os.getcwd())
                s['peak'] = max(s['peak'], s['active'])
                temporary = root + '/counts-' + str(os.getpid()) + '.json'
                with open(temporary, 'w') as data: json.dump(s, data)
                os.replace(temporary, root + '/counts.json')
                return s
        def generate():
            update(1)
            deadline = time.monotonic() + 3
            while True:
                with open(root + '/counts.json') as f:
                    fcntl.flock(f, fcntl.LOCK_SH)
                    s = json.load(f)
                if s['peak'] >= 2: break
                if time.monotonic() > deadline: sys.exit(61)
                time.sleep(0.01)
            if \(waitsForStop ? "True" : "False"):
                while True: time.sleep(0.05)
            path = glob.glob('Feature*.m')[0]
            with open(path) as f: original = f.read()
            code = original.replace('return 1', 'return 42')
            update(-1)
            return '```objective-c\\n' + code + '\\n```'
        if '\(kind)' != 'acp':
            sys.stdin.read()
            result = generate()
            if '\(kind)' == 'codex':
                send({'type':'item.completed','item':{'type':'agent_message','text':result}})
            else: send({'type':'result','is_error':False,'result':result})
        else:
            prompt_id = None
            for line in sys.stdin:
                r = json.loads(line)
                if r.get('id') == 800 and 'method' not in r:
                    with open(root + '/approval-' + str(os.getpid()) + '.json', 'w') as f: json.dump(r, f)
                    outcome = r.get('result', {}).get('outcome', {})
                    if outcome.get('optionId') == 'single-use':
                        result = generate()
                        send({'method':'session/update','params':{'sessionId':'fixture','update':{'sessionUpdate':'agent_message_chunk','content':{'text':result}}}})
                        send({'id':prompt_id,'result':{'stopReason':'end_turn'}})
                    else: send({'id':prompt_id,'result':{'stopReason':'cancelled'}})
                    continue
                if 'id' not in r: continue
                method = r.get('method')
                result = {}
                if method == 'session/new': result = {'sessionId':'fixture'}
                if method == 'session/prompt':
                    if \(permission ? "True" : "False"):
                        prompt_id = r['id']
                        send({'id':800,'method':'session/request_permission','params':{'sessionId':'fixture',
                            'toolCall':{'title':'Run fixture','kind':'execute','rawInput':{'command':'fixture build'}},
                            'options':[{'optionId':'persistent','kind':'allow_always','name':'Always'},
                                {'optionId':'single-use','kind':'allow_once','name':'Once'}]}})
                        continue
                    code = generate()
                    send({'method':'session/update','params':{'sessionId':'fixture','update':{'sessionUpdate':'agent_message_chunk','content':{'text':code}}}})
                    result = {'stopReason':'end_turn'}
                send({'id':r['id'],'result':result})
        """.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    }

    @MainActor func state(kind: String) -> AppState {
        let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
        let config = APIConfig(name: "Parallel fixture", provider: "本机智能体", concurrentLimit: 2, agentName: "Fixture")
        state.apiConfigs = [config]
        state.activeConfigID = config.id
        state.projectPath = project.path
        state.blacklistRules = []
        state.buildSettings.requireBuild = false
        state.agents = [DetectedAgent(name: "Fixture", cliPath: kind == "acp" ? nil : executable.path,
            adapterPath: kind == "acp" ? executable.path : nil, acpArguments: [], execKind: kind == "acp" ? nil : kind)]
        return state
    }

    func counts() -> [String: Any] {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("counts.json")),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

@MainActor @Test(arguments: ["codex", "claude", "acp"])
func localAgentsOverlapIndependentFilesWithBoundedConcurrency(kind: String) async throws {
    let fixture = try ParallelAgentFixture(kind: kind)
    defer { fixture.remove() }
    let state = fixture.state(kind: kind)
    state.startRefactor(source: "full")
    try await finishRun(state)
    #expect(state.failedFiles.isEmpty, Comment(rawValue: state.executionOutput))
    #expect(fixture.counts()["peak"] as? Int == 2)
    #expect(fixture.counts()["started"] as? Int == 4)
    let workspaces = try #require(fixture.counts()["workspaces"] as? [String])
    #expect(Set(workspaces).count == 4)
    #expect(workspaces.allSatisfy { !FileManager.default.fileExists(atPath: $0) })
    #expect(state.candidates.count == 4)
    #expect(state.failedFiles.isEmpty)
    for index in 0..<4 {
        let path = fixture.project.appendingPathComponent("Feature\(index).m")
        #expect(state.candidates[path.path]?.contains("result\(index)(void) { return 42;") == true)
        #expect(try String(contentsOf: path, encoding: .utf8).contains("return 1"))
    }
}

@MainActor @Test(arguments: ["codex", "claude", "acp"])
func rejectingAllAgentPermissionsNeverLaunchesAWorker(kind: String) async throws {
    let fixture = try ParallelAgentFixture(kind: kind)
    defer { fixture.remove() }
    let state = fixture.state(kind: kind)
    state.permissionPolicy = "自动拒绝"
    state.startRefactor(source: "full")
    try await finishRun(state)
    #expect(fixture.counts().isEmpty)
    #expect(state.candidates.isEmpty)
    #expect(state.failedFiles.count == 4)
    #expect(state.permissionRequests.isEmpty)
}

@MainActor @Test(arguments: ["codex", "acp"])
func stopCancelsEveryActiveLocalAgentAndDoesNotStartQueuedFiles(kind: String) async throws {
    let fixture = try ParallelAgentFixture(kind: kind, waitsForStop: true)
    defer { fixture.remove() }
    let state = fixture.state(kind: kind)
    state.startRefactor(source: "full")
    let deadline = Date().addingTimeInterval(15)
    while (fixture.counts()["started"] as? Int ?? 0) < 2 && state.isRunning && Date() < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    state.stopRun()
    try await finishRun(state)
    #expect(fixture.counts()["started"] as? Int == 2, Comment(rawValue: state.executionOutput))
    let workspaces = try #require(fixture.counts()["workspaces"] as? [String])
    #expect(workspaces.allSatisfy { !FileManager.default.fileExists(atPath: $0) })
    #expect(state.candidates.isEmpty)
    #expect(state.failedFiles.isEmpty)
    #expect(state.currentStatusText == "当前状态：已停止")
}

@MainActor @Test func parallelACPApprovalsShowContextAndReturnIndependentOnceChoices() async throws {
    let fixture = try ParallelAgentFixture(kind: "acp", permission: true)
    defer { fixture.remove() }
    let state = fixture.state(kind: "acp")
    state.permissionPolicy = "询问我（推荐）"
    state.startRefactor(source: "full")
    let deadline = Date().addingTimeInterval(8)
    var approved = 0
    while state.isRunning && Date() < deadline {
        if state.permissionRequests.count >= 2 || (approved > 0 && !state.permissionRequests.isEmpty) {
            let request = try #require(state.permissionRequests.first)
            #expect(request.detail.contains("Feature"))
            #expect(request.detail.contains("fixture build"))
            state.answerPermission(true, requestID: request.id)
            approved += 1
        }
        try await Task.sleep(for: .milliseconds(10))
    }
    if state.isRunning { state.stopRun() }
    try await finishRun(state)
    #expect(approved == 4)
    #expect(state.candidates.count == 4)
    #expect(state.permissionRequests.isEmpty)
    #expect(fixture.counts()["peak"] as? Int == 2)
    let approvals = try FileManager.default.contentsOfDirectory(at: fixture.root, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix("approval-") }
    #expect(approvals.count == 4)
    for url in approvals {
        #expect(try String(contentsOf: url, encoding: .utf8).contains("single-use"))
    }
}
