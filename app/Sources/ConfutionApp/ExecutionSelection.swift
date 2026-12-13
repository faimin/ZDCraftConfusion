import Foundation

/// Immutable routing inputs captured before the asynchronous task starts.
struct RefactorTarget {
    let config: APIConfig
    let agent: DetectedAgent?
    let command: String
    let llamaCLI: String
    let ggufFiles: [String]
    var permissionPolicy: String = "自动允许"
}

@MainActor
extension AppState {
    func activeConfig() -> APIConfig? {
        apiConfigs.first { $0.id == activeConfigID }
    }

    /// Completeness only. Credentials, login and endpoint reachability are
    /// checked by the provider at execution time, never implied by this list.
    func configIssues(_ config: APIConfig) -> [String] {
        if !config.enabled { return ["此配置已停用，请先启用"] }
        if config.isLocalAgentProvider {
            let command = (config.agentCommand ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !command.isEmpty {
                guard let first = AgentDiscovery.splitCommand(command).first else { return ["请填写智能体命令"] }
                let path = first.contains("/") ? first : ProcessRunner.which(first)
                guard let path, FileManager.default.isExecutableFile(atPath: path) else { return ["未找到自定义命令的可执行文件"] }
                return []
            }
            guard let name = config.agentName, !name.isEmpty else { return ["请选择此配置使用的本机智能体"] }
            guard let agent = agents.first(where: { $0.name == name }), agent.isInstalled else { return ["未检测到 \(name)，请重新检测或安装"] }
            return agent.hasTransport ? [] : ["\(name) 需要配置自定义 ACP 命令"]
        }
        var issues: [String] = []
        if config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append("请填写或选择模型") }
        if config.provider == "本地 GGUF 模型" {
            if !config.model.isEmpty, (try? LocalModels.resolveGGUFPath(selected: config.model, discovered: ggufFiles)) == nil {
                issues.append("所选 GGUF 文件不存在")
            }
            if !FileManager.default.isExecutableFile(atPath: llamaCLIPath) { issues.append("请选择 llama-cli 可执行文件") }
        } else {
            if config.needsAPIKey && config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append("请填写 API Key") }
            if let url = URL(string: config.apiURL), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil {
                // Valid endpoint shape; no connection is attempted here.
            } else { issues.append("请填写有效的 API 地址") }
        }
        return issues
    }

    func configStatus(_ config: APIConfig) -> String {
        if !config.enabled { return "已停用" }
        return configIssues(config).isEmpty ? "已配置" : "待配置"
    }

    @discardableResult
    func activateConfig(_ id: UUID?) -> Bool {
        guard !isRunning else { return false }
        if let id {
            guard let config = apiConfigs.first(where: { $0.id == id }), configIssues(config).isEmpty else { return false }
        }
        activeConfigID = id
        saveConfiguration()
        return true
    }

    func removeConfig(_ id: UUID) {
        guard !isRunning else { return }
        apiConfigs.removeAll { $0.id == id }
        if selectedConfigID == id { selectedConfigID = apiConfigs.first?.id }
        // Deletion must require a new explicit choice, never use another API.
        if activeConfigID == id { activeConfigID = nil }
        saveConfiguration()
    }

    func selectAgentForEditing(_ agent: DetectedAgent) {
        guard agent.isInstalled else { return }
        if let index = apiConfigs.firstIndex(where: { $0.id == selectedConfigID }), apiConfigs[index].isLocalAgentProvider {
            apiConfigs[index].agentName = agent.name
            apiConfigs[index].agentCommand = ""
        } else {
            let config = APIConfig(name: "\(agent.name)（本机）", provider: "本机智能体", agentName: agent.name)
            apiConfigs.append(config)
            selectedConfigID = config.id
        }
    }

    func executionTarget() throws -> RefactorTarget {
        guard let config = activeConfig() else {
            throw APIClientError.other("请在「本次使用」中选择一个已配置的模型或智能体")
        }
        let issues = configIssues(config)
        guard issues.isEmpty else { throw APIClientError.other("\(config.displayName)：\(issues.joined(separator: "；"))") }
        return RefactorTarget(
            config: config,
            agent: config.isLocalAgentProvider ? agents.first { $0.name == config.agentName } : nil,
            command: (config.agentCommand ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            llamaCLI: llamaCLIPath, ggufFiles: ggufFiles, permissionPolicy: permissionPolicy)
    }
}
