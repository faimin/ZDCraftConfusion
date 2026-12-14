import Foundation
import Testing
@testable import ConfutionApp

struct ACPFixture {
    let root: URL
    let script: URL
    init(legacy: Bool = false, startupDelay: Int = 0) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("agent-settings-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        script = root.appendingPathComponent("fixture.py")
        let program = #"""
        import json, sys
        legacy = "--legacy" in sys.argv
        current_model = "model-a"
        def options():
            return [
                {"id":"chosen-model","category":"model","name":"Model","type":"select","currentValue":current_model,
                 "options":[{"value":"model-a","name":"Model A"},{"value":"model-b","name":"Model B"}]},
                {"id":"thinking","category":"thought_level","name":"Effort","type":"select","currentValue":"low",
                 "options":[{"value":("high" if current_model == "model-b" else "low"),"name":"Level"}]}]
        def send(value):
            print(json.dumps(value), flush=True)
        for line in sys.stdin:
            request = json.loads(line)
            with open("requests.jsonl", "a") as f:
                f.write(json.dumps(request) + "\n")
            if "method" not in request:
                continue
            method = request["method"]
            if "id" not in request:
                continue
            params = request.get("params", {})
            result = {}
            if method == "session/new":
                result = {"sessionId":"fixture", "configOptions":options()}
                if legacy:
                    result["configOptions"] = [options()[1]]
                    result["models"] = {"availableModels":[{"modelId":"model-a","name":"A"},{"modelId":"model-b","name":"B"}]}
            elif method == "model/list":
                result = {"data":[{"id":"display-id","model":"codex-model","displayName":"Available model","isDefault":True,
                          "supportedReasoningEfforts":[{"reasoningEffort":"high","description":"Deep"}]}],"nextCursor":None}
            elif method == "session/set_model":
                current_model = params["modelId"]
                send({"jsonrpc":"2.0", "method":"session/update", "params":{"sessionId":"fixture", "update":{"sessionUpdate":"config_option_update", "configOptions":options()}}})
            elif method == "session/set_config_option":
                if params["configId"] == "chosen-model":
                    current_model = params["value"]
                result = {"configOptions":options()}
            elif method == "session/prompt":
                send({"jsonrpc":"2.0", "id":800, "method":"session/request_permission",
                      "params":{"sessionId":"fixture", "toolCall":{"title":"Write candidate"}, "options":[
                        {"optionId":"opaque-deny","kind":"reject_once","name":"No"},
                        {"optionId":"opaque-persist","kind":"allow_always","name":"Always"}]}})
                response = json.loads(sys.stdin.readline())
                with open("permission.json", "w") as f:
                    json.dump(response, f)
                if response.get("result", {}).get("outcome", {}).get("optionId") != "opaque-persist":
                    send({"jsonrpc":"2.0", "id":request["id"], "error":{"code":-32000,"message":"wrong permission option"}})
                    continue
                result = {"stopReason":"end_turn"}
            send({"jsonrpc":"2.0", "id":request["id"], "result":result})
        """#
        try ("import time; time.sleep(\(startupDelay))\n" + program).write(to: script, atomically: true, encoding: .utf8)
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
    var python: String { ProcessRunner.which("python3") ?? "/usr/bin/python3" }
}

@Test(.timeLimit(.minutes(1)), arguments: [0, 6])
func acpApprovesOpaquePermissionOptionByKind(startupDelay: Int) async throws {
    let fixture = try ACPFixture(startupDelay: startupDelay)
    defer { fixture.remove() }
    let client = ACPClient(cwd: fixture.root.path) { _, _ in true }
    try await withACPTestClient(client) {
        _ = try await client.start(executable: fixture.python, arguments: [fixture.script.path])
        _ = try await client.runPrompt("fixture")
    }
    let reply = try #require(JSONValue(data: Data(contentsOf: fixture.root.appendingPathComponent("permission.json"))))
    #expect(reply["result"]["outcome"]["optionId"] == .string("opaque-persist"),
            "Full access must select the advertised allow_always optionId, even when the ID is opaque")
}

@Test func acpSetsModelThenDependentEffortBeforePrompt() async throws {
    let fixture = try ACPFixture()
    defer { fixture.remove() }
    let client = ACPClient(cwd: fixture.root.path) { _, _ in true }
    _ = try await client.start(executable: fixture.python, arguments: [fixture.script.path])
    _ = try await client.runPrompt("fixture", model: "model-b", effort: "high")
    await client.shutdown()
    let requests = try String(contentsOf: fixture.root.appendingPathComponent("requests.jsonl"), encoding: .utf8)
        .split(separator: "\n").compactMap { JSONValue(line: String($0)) }
    let settings = requests.filter { $0["method"].stringValue == "session/set_config_option" }
    #expect(settings.map { $0["params"]["configId"].stringValue } == ["chosen-model", "thinking"])
    #expect(settings.map { $0["params"]["value"].stringValue } == ["model-b", "high"])
    #expect(requests.last?["method"].stringValue == "session/prompt")
}

@Test func acpRejectsUnsupportedEffortWithoutSendingPrompt() async throws {
    let fixture = try ACPFixture()
    defer { fixture.remove() }
    let client = ACPClient(cwd: fixture.root.path) { _, _ in true }
    _ = try await client.start(executable: fixture.python, arguments: [fixture.script.path])
    var rejected = false
    do { _ = try await client.runPrompt("fixture", model: "model-b", effort: "nonexistent"); }
    catch { rejected = error.localizedDescription.contains("nonexistent") }
    await client.shutdown()
    let requests = try String(contentsOf: fixture.root.appendingPathComponent("requests.jsonl"), encoding: .utf8)
    #expect(rejected)
    #expect(!requests.contains("session/prompt"))
}

@Test func codexModelDiscoveryUsesCatalogWithoutStartingATurn() async throws {
    let fixture = try ACPFixture()
    defer { fixture.remove() }
    let client = ACPClient(cwd: fixture.root.path) { _, _ in false }
    _ = try await client.start(executable: fixture.python, arguments: [fixture.script.path])
    let options = try await client.queryCodexModels()
    await client.shutdown()
    #expect(options.models.map(\.id) == ["codex-model"])
    #expect(options.modelEfforts[""]?.map(\.id) == ["high"])
    #expect(options.modelEfforts["codex-model"]?.map(\.id) == ["high"])
    let requests = try String(contentsOf: fixture.root.appendingPathComponent("requests.jsonl"), encoding: .utf8)
    #expect(requests.contains("model/list"))
    #expect(!requests.contains("session/new"))
    #expect(!requests.contains("turn/start"))
}

@Test func fullAccessACPAllowsApprovedFileOutsideSessionDirectory() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("acp-access-\(UUID())")
    let session = root.appendingPathComponent("session")
    try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("shared.swift")
    let fixture = try ACPFixture()
    defer { fixture.remove() }
    let client = ACPClient(cwd: session.path) { _, _ in true }
    _ = try await client.start(executable: fixture.python, arguments: [fixture.script.path])
    _ = try await client.prepareSession()
    let request: JSONValue = .object([
        "jsonrpc": .string("2.0"), "id": .int(5), "method": .string("fs/write_text_file"),
        "params": .object(["sessionId": .string("fixture"), "path": .string(file.path), "content": .string("approved")]),
    ])
    await client.handleLine(String(decoding: request.serialized(), as: UTF8.self))
    #expect(FileManager.default.fileExists(atPath: file.path))
    await client.shutdown()
}

@Test func acpLegacyModelNotificationUpdatesDependentEffort() async throws {
    let fixture = try ACPFixture(legacy: true)
    defer { fixture.remove() }
    let client = ACPClient(cwd: fixture.root.path) { _, _ in true }
    _ = try await client.start(executable: fixture.python, arguments: [fixture.script.path, "--legacy"])
    var succeeded = false
    do { _ = try await client.runPrompt("fixture", model: "model-b", effort: "high"); succeeded = true } catch {}
    await client.shutdown()
    #expect(succeeded)
}

@Test func metadataSessionRefusesFilesystemAndDoesNotAdvertiseIt() async throws {
    let fixture = try ACPFixture()
    defer { fixture.remove() }
    let client = ACPClient(cwd: fixture.root.path, filesystemAccess: false) { _, _ in true }
    _ = try await client.start(executable: fixture.python, arguments: [fixture.script.path])
    _ = try await client.prepareSession()
    let file = fixture.root.appendingPathComponent("metadata-write.swift")
    let request: JSONValue = .object([
        "jsonrpc": .string("2.0"), "id": .int(9), "method": .string("fs/write_text_file"),
        "params": .object(["sessionId": .string("fixture"), "path": .string(file.path), "content": .string("denied")]),
    ])
    await client.handleLine(String(decoding: request.serialized(), as: UTF8.self))
    await client.shutdown()
    #expect(!FileManager.default.fileExists(atPath: file.path))
    let requests = try String(contentsOf: fixture.root.appendingPathComponent("requests.jsonl"), encoding: .utf8)
        .split(separator: "\n").compactMap { JSONValue(line: String($0)) }
    let initialize = try #require(requests.first { $0["method"].stringValue == "initialize" })
    #expect(initialize["params"]["clientCapabilities"]["fs"]["readTextFile"] == .bool(false))
    #expect(initialize["params"]["clientCapabilities"]["fs"]["writeTextFile"] == .bool(false))
}

@Test func codexCacheKeepsReasoningLevelsPerModel() throws {
    let data = Data(#"{"models":[{"slug":"a","supported_reasoning_levels":[{"effort":"low"}]},{"slug":"b","supported_reasoning_levels":[{"effort":"high"}]}]}"#.utf8)
    let options = AgentLaunchOptions.builtinOptions(agentName: "Codex", cacheData: data)
    #expect(options.modelEfforts["a"]?.map(\.id) == ["low"])
    #expect(options.modelEfforts["b"]?.map(\.id) == ["high"])
    #expect(options.efforts.isEmpty)
}

@Test(arguments: [false, true]) func acpRejectsUnrelatedSessionFileCallbacks(initialized: Bool) async throws {
    let fixture = try ACPFixture()
    defer { fixture.remove() }
    let client = ACPClient(cwd: fixture.root.path) { _, _ in true }
    if initialized {
        _ = try await client.start(executable: fixture.python, arguments: [fixture.script.path])
        _ = try await client.prepareSession()
    }
    let file = fixture.root.appendingPathComponent("unrelated.swift")
    let request: JSONValue = .object([
        "jsonrpc": .string("2.0"), "id": .int(10), "method": .string("fs/write_text_file"),
        "params": .object(["sessionId": .string("wrong-session"), "path": .string(file.path), "content": .string("denied")]),
    ])
    await client.handleLine(String(decoding: request.serialized(), as: UTF8.self))
    await client.shutdown()
    #expect(!FileManager.default.fileExists(atPath: file.path))
}
