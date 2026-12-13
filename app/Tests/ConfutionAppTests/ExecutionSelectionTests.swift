import Foundation
import Testing
@testable import ConfutionApp

/// Starting an incomplete or disabled configuration must never launch work.
@MainActor
@Test func incompleteAndDisabledConfigurationsDoNotStart() {
    for config in [
        APIConfig(name: "未配置OpenAI 兼容", provider: "OpenAI 兼容", model: ""),
        APIConfig(name: "已停用", provider: "OpenAI", apiKey: "fixture", model: "fixture", enabled: false)
    ] {
        let state = AppState(detectAgents: false)
        state.apiConfigs = [config]
        state.selectedConfigID = config.id
        state.activeConfigID = config.id
        state.projectPath = "/fixture"
        state.scannedFiles = [SourceFileRef(relativePath: "File.swift", absolutePath: "/fixture/File.swift", size: 1)]
        state.startRefactor(source: "full")
        #expect(!state.isRunning)
        state.stopRun()
    }
}

@MainActor
@Test func editingAnotherProviderDoesNotChangeExecutionTarget() throws {
    let state = AppState(detectAgents: false)
    let cloud = APIConfig(name: "OpenAI 兼容", provider: "OpenAI 兼容")
    let local = APIConfig(name: "本机助手", provider: "本机智能体", agentName: "Codex")
    state.agents = [DetectedAgent(name: "Codex", cliPath: "/fixture/codex", adapterPath: nil, acpArguments: [], execKind: "codex")]
    state.apiConfigs = [cloud, local]
    #expect(state.activateConfig(local.id))
    state.selectedConfigID = cloud.id
    #expect(try state.executionTarget().config.id == local.id)
    #expect(!state.activateConfig(cloud.id))
    #expect(state.activeConfigID == local.id)
    state.apiConfigs[0].apiKey = "fixture-secret"
    state.apiConfigs[0].model = "fixture-model"
    #expect(state.activateConfig(cloud.id))
    #expect(try state.executionTarget().config.id == cloud.id)
}

@MainActor
@Test func localAgentBelongsToItsConfigurationAndSnapshot() throws {
    let state = AppState(detectAgents: false)
    let codex = DetectedAgent(name: "Codex", cliPath: "/fixture/codex", adapterPath: nil, acpArguments: [], execKind: "codex")
    let claude = DetectedAgent(name: "Claude Code", cliPath: "/fixture/claude", adapterPath: nil, acpArguments: [], execKind: "claude")
    let cloud = APIConfig(name: "OpenAI 兼容", provider: "OpenAI 兼容")
    state.apiConfigs = [cloud]
    state.selectedConfigID = cloud.id
    state.agents = [codex, claude]
    state.selectAgentForEditing(codex)
    let localID = try #require(state.selectedConfigID)
    #expect(state.apiConfigs[0] == cloud)
    #expect(state.apiConfigs.count == 2)
    #expect(state.activateConfig(localID))
    let snapshot = try state.executionTarget()
    state.selectedAgentName = "Claude Code"
    state.customAgentCommand = "/must/not/override acp"
    #expect(try state.executionTarget().agent?.name == "Codex")
    state.selectAgentForEditing(claude)
    #expect(try state.executionTarget().agent?.name == "Claude Code")
    #expect(snapshot.agent?.name == "Codex")
    #expect(snapshot.command.isEmpty)
}

@MainActor
@Test func activeSelectionPersistsAndDeletionDoesNotFallBack() throws {
    let store = MemoryConfigurationStorage()
    let state = AppState(detectAgents: false, configurationStore: store)
    let first = APIConfig(name: "A", provider: "OpenAI", apiKey: "fixture", model: "a")
    let second = APIConfig(name: "B", provider: "OpenAI", apiKey: "fixture", model: "b")
    state.apiConfigs = [first, second]
    state.selectedConfigID = first.id
    #expect(state.activateConfig(second.id))
    let restored = AppState(detectAgents: false, configurationStore: store)
    #expect(restored.selectedConfigID == first.id)
    #expect(try restored.executionTarget().config.id == second.id)
    restored.removeConfig(second.id)
    #expect(restored.activeConfigID == nil)
    #expect(throws: (any Error).self) { try restored.executionTarget() }
    #expect(restored.apiConfigs.count == 1)
}

@MainActor
@Test func invalidSelectionAndRunningTaskNeverSwitchProviders() throws {
    let state = AppState(detectAgents: false)
    let first = APIConfig(name: "A", provider: "OpenAI", apiKey: "fixture", model: "a")
    let second = APIConfig(name: "B", provider: "OpenAI", apiKey: "fixture", model: "b")
    state.apiConfigs = [first, second]
    state.activeConfigID = UUID()
    #expect(throws: (any Error).self) { try state.executionTarget() }
    state.activeConfigID = first.id
    state.isRunning = true
    #expect(!state.activateConfig(second.id))
    #expect(state.activeConfigID == first.id)
    state.isRunning = false
    state.apiConfigs[0].enabled = false
    #expect(throws: (any Error).self) { try state.executionTarget() }
    #expect(state.activeConfigID == first.id)
}

@MainActor
@Test func legacyConfigurationMigratesAgentAndKeepsExplicitTarget() throws {
    let source = AppState(detectAgents: false)
    let local = APIConfig(name: "旧本机配置", provider: "本机智能体")
    source.apiConfigs = [APIConfig(name: "OpenAI 兼容"), local]
    source.selectedConfigID = local.id
    source.selectedAgentName = "Codex"
    source.customAgentCommand = "/bin/cat"
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(WorkspaceConfiguration(state: source))) as? [String: Any])
    json["version"] = 1
    json.removeValue(forKey: "activeConfigID")
    let store = MemoryConfigurationStorage()
    try store.save(JSONSerialization.data(withJSONObject: json))
    let restored = AppState(detectAgents: false, configurationStore: store)
    #expect(restored.activeConfigID == local.id)
    #expect(restored.selectedConfig()?.agentName == "Codex")
    #expect(restored.selectedConfig()?.agentCommand == "/bin/cat")
    #expect(try restored.executionTarget().command == "/bin/cat")
}
