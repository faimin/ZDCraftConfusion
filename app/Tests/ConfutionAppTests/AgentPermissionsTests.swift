import Foundation
import Testing
@testable import ConfutionApp

@Test func deniedACPReadRepliesWithErrorInsteadOfBlockingAgent() async throws {
    let fixture = try ACPFixture()
    defer { fixture.remove() }
    try #"""
    import json, sys
    def send(v): print(json.dumps(v), flush=True)
    for line in sys.stdin:
        r = json.loads(line)
        if 'id' not in r: continue
        result = {}
        if r.get('method') == 'session/new': result = {'sessionId':'fixture'}
        if r.get('method') == 'session/prompt':
            send({'id':800,'method':'fs/read_text_file','params':{'sessionId':'fixture','path':'private.txt'}})
            response = json.loads(sys.stdin.readline())
            with open('denied-read.json', 'w') as f: json.dump(response, f)
            result = {'stopReason':'end_turn'}
        send({'id':r['id'],'result':result})
    """#.write(to: fixture.script, atomically: true, encoding: .utf8)
    let client = ACPClient(cwd: fixture.root.path, fullAccess: false) { _, _ in false }
    _ = try await client.start(executable: fixture.python, arguments: [fixture.script.path])
    let deadline = Task {
        do { try await Task.sleep(for: .seconds(3)); await client.shutdown() } catch {}
    }
    var finished = false
    do { _ = try await client.runPrompt("fixture"); finished = true } catch {}
    deadline.cancel()
    await client.shutdown()
    #expect(finished)
    let replyData = try? Data(contentsOf: fixture.root.appendingPathComponent("denied-read.json"))
    let reply = replyData.flatMap { JSONValue(data: $0) }
    #expect(reply?["id"] == .int(800))
    #expect(reply?["error"]["code"] == .int(-32000))
    #expect(reply?["result"] == .null)
}

@MainActor @Test func concurrentPermissionsQueueAndStaleAnswersCannotApproveNextRequest() async throws {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.permissionPolicy = "询问我（推荐）"
    let first = Task { await state.requestPermission(title: "first", detail: "A.swift") }
    while state.permissionRequests.count != 1 { await Task.yield() }
    let firstID = try #require(state.permissionRequests.first?.id)
    let second = Task { await state.requestPermission(title: "second", detail: "B.swift") }
    while state.permissionRequests.count != 2 { await Task.yield() }
    #expect(state.pendingPermissionTitle == "first")
    state.answerPermission(true, requestID: firstID)
    #expect(await first.value)
    #expect(state.pendingPermissionTitle == "second")
    state.answerPermission(true, requestID: firstID)
    #expect(state.permissionRequests.count == 1)
    state.stopRun()
    #expect(await second.value == false)
    #expect(state.permissionRequests.isEmpty)
}

@MainActor @Test func cancellingQueuedRequestPreservesOtherApprovalAndLateSessionIsDenied() async throws {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.permissionPolicy = "询问我（推荐）"
    let first = Task { await state.requestPermission(title: "first", detail: "A.swift") }
    while state.permissionRequests.count != 1 { await Task.yield() }
    let second = Task { await state.requestPermission(title: "second", detail: "B.swift") }
    while state.permissionRequests.count != 2 { await Task.yield() }
    second.cancel()
    #expect(await second.value == false)
    #expect(state.pendingPermissionTitle == "first")
    state.answerPermission(true)
    #expect(await first.value)
    #expect(await state.requestPermission(title: "late", detail: "", sessionID: UUID()) == false)
}

@Test func manualACPOnlyAllowsOnceAndIncludesToolDetails() {
    let options: JSONValue = .array([
        .object(["optionId": .string("persistent"), "kind": .string("allow_always")]),
        .object(["optionId": .string("single"), "kind": .string("allow_once")])
    ])
    #expect(AgentLaunchOptions.permissionOption(in: options, fullAccess: false) == "single")
    let onlyPersistent: JSONValue = .array([.object(["optionId": .string("p"), "kind": .string("allow_always")])])
    #expect(AgentLaunchOptions.permissionOption(in: onlyPersistent, fullAccess: false) == nil)
    let tool: JSONValue = .object(["kind": .string("execute"), "rawInput": .object(["command": .string("swift build")]),
        "locations": .array([.object(["path": .string("Feature.swift")])])])
    let detail = AgentLaunchOptions.permissionDetail(tool)
    #expect(detail.contains("swift build"))
    #expect(detail.contains("Feature.swift"))
}

@MainActor @Test func cancellingPermissionWaitDismissesItWithoutStoppingOtherWork() async {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.permissionPolicy = "询问我（推荐）"
    let task = Task { await state.requestPermission(title: "读取文件", detail: "Feature.swift") }
    while state.pendingPermissionTitle == nil { await Task.yield() }
    task.cancel()
    // Bounded observation so the old implementation fails instead of hanging.
    for _ in 0..<100 { await Task.yield() }
    #expect(state.pendingPermissionTitle == nil)
    state.answerPermission(false)
    #expect(await task.value == false)
}

@MainActor @Test func chosenPermissionPolicySurvivesRelaunch() {
    let store = MemoryConfigurationStorage()
    let state = AppState(detectAgents: false, configurationStore: store)
    state.permissionPolicy = "询问我（推荐）"
    state.saveConfiguration()
    let restored = AppState(detectAgents: false, configurationStore: store)
    #expect(restored.permissionPolicy == "询问我（推荐）")
}

@MainActor @Test func legacyProviderBecomesGenericWithoutLosingConnectionOrSelection() {
    let store = MemoryConfigurationStorage()
    let state = AppState(detectAgents: false, configurationStore: store)
    let legacy = APIConfig(name: "豆包（待配置）", provider: "Doubao", apiKey: "fixture-secret",
        apiURL: "https://fixture.invalid/custom/chat/completions", model: "saved-model")
    state.apiConfigs = [legacy]
    state.activeConfigID = legacy.id
    state.selectedConfigID = legacy.id
    state.saveConfiguration()
    let restored = AppState(detectAgents: false, configurationStore: store)
    #expect(restored.apiConfigs[0].name == "OpenAI 兼容（待配置）")
    #expect(restored.apiConfigs[0].provider == "OpenAI 兼容（自定义）")
    #expect(restored.apiConfigs[0].id == legacy.id)
    #expect(restored.apiConfigs[0].apiKey == legacy.apiKey)
    #expect(restored.apiConfigs[0].apiURL == legacy.apiURL)
    #expect(restored.apiConfigs[0].model == legacy.model)
    #expect(restored.activeConfigID == legacy.id)
    #expect(restored.selectedConfigID == legacy.id)
    #expect(!ConfutionConstants.allProviders.contains("Doubao"))
    #expect(APIConfig().provider == "OpenAI 兼容（自定义）")
}
