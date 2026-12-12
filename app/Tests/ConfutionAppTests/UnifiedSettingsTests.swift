import Foundation
import Testing
@testable import ConfutionApp

@MainActor @Test func newWorkspacePrefersLocalAgentAndCompatibleAPI() {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    #expect(state.apiConfigs.map(\.provider) == ["本机智能体", "OpenAI 兼容（自定义）"])
    #expect(state.apiConfigs[0].apiURL.isEmpty)
    #expect(state.apiConfigs[1].apiURL == ConfutionConstants.extendedDefaultURLs["OpenAI 兼容（自定义）"])
    #expect(state.permissionPolicy == "自动允许")
    #expect(Array(ConfutionConstants.allProviders.prefix(2)) == ["本机智能体", "OpenAI 兼容（自定义）"])
}

@MainActor @Test(arguments: [1, 2, 3]) func migrationEnablesFullAccessAndPreservesSavedProvider(version: Int) throws {
    let store = MemoryConfigurationStorage()
    let state = AppState(detectAgents: false, configurationStore: store)
    let cloud = APIConfig(name: "existing", provider: "OpenAI", apiKey: "fixture", model: "saved-model")
    state.apiConfigs = [cloud]
    state.activeConfigID = cloud.id
    state.selectedConfigID = cloud.id
    state.permissionPolicy = "询问我（推荐）"
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(WorkspaceConfiguration(state: state))) as? [String: Any])
    json["version"] = version
    try store.save(JSONSerialization.data(withJSONObject: json))
    let restored = AppState(detectAgents: false, configurationStore: store)
    #expect(restored.activeConfigID == cloud.id)
    #expect(restored.apiConfigs == [cloud])
    #expect(restored.permissionPolicy == "自动允许")
}

@MainActor @Test func modelAndEffortPersistAndExecutionSnapshotDoesNotChange() throws {
    let store = MemoryConfigurationStorage()
    let state = AppState(detectAgents: false, configurationStore: store)
    let config = APIConfig(name: "Local", provider: "本机智能体", model: "fixture-model", agentName: "Codex", agentEffort: "high")
    state.agents = [DetectedAgent(name: "Codex", cliPath: "/fixture/codex", adapterPath: nil, acpArguments: [], execKind: "codex")]
    state.apiConfigs = [config]
    state.selectedConfigID = config.id
    #expect(state.activateConfig(config.id))
    let snapshot = try state.executionTarget()
    state.apiConfigs[0].model = "new-model"
    state.apiConfigs[0].agentEffort = "low"
    #expect(snapshot.config.model == "fixture-model")
    #expect(snapshot.config.agentEffort == "high")
    state.saveConfiguration()
    let restored = AppState(detectAgents: false, configurationStore: store)
    #expect(restored.apiConfigs[0].model == "new-model")
    #expect(restored.apiConfigs[0].agentEffort == "low")
}

@MainActor @Test func pickingLocalModelCreatesGGUFConfigurationAndOpensSettings() {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    let agent = state.apiConfigs[0]
    state.selectedConfigID = agent.id
    state.selectGGUFModel("/fixture/model.gguf")
    #expect(state.apiConfigs.first { $0.id == agent.id } == agent)
    #expect(state.selectedConfig()?.provider == "本地 GGUF 模型")
    #expect(state.selectedConfig()?.model == "/fixture/model.gguf")
    #expect(state.section == .settings)
    #expect(state.settingsTab == .models)
}

@MainActor @Test func modelQueryResultsStayWithOriginalConnection() throws {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    let a = APIConfig(name: "A", provider: "OpenAI", apiKey: "fixture-a", apiURL: "https://a.invalid/v1/chat/completions")
    let b = APIConfig(name: "B", provider: "OpenAI", apiKey: "fixture-b", apiURL: "https://b.invalid/v1/chat/completions")
    state.apiConfigs = [a, b]
    state.selectedConfigID = b.id
    #expect(!state.acceptModelQuery(["a-model"], for: a))
    #expect(state.modelQueryResult.isEmpty)
    state.selectedConfigID = a.id
    #expect(state.acceptModelQuery(["a-model"], for: a))
    #expect(state.modelQueryResult == ["a-model"])
    state.apiConfigs[0].apiKey = "changed-key"
    #expect(state.modelQueryResult.isEmpty)
    #expect(!state.acceptModelQuery(["old-connection-model"], for: a))
    state.apiConfigs.removeFirst()
    #expect(!state.acceptModelQuery(["deleted-model"], for: a))
}
