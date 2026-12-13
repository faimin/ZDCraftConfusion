import Foundation

struct AgentACPLaunch {
    let executable: String
    let arguments: [String]
    let environment: [String: String]
}

@MainActor
extension AppState {
    func openModelSettings() {
        section = .settings
        settingsTab = .models
    }

    func addModelConfiguration(provider: String = "本机智能体") {
        let config = APIConfig(name: provider == "本机智能体" ? "本机智能体" : "新服务",
            provider: provider,
            apiURL: ConfutionConstants.providerDefaultURLs[provider] ?? ConfutionConstants.extendedDefaultURLs[provider] ?? "",
            agentName: provider == "本机智能体" ? agents.first(where: { $0.isInstalled && $0.hasTransport })?.name : nil)
        apiConfigs.append(config)
        selectedConfigID = config.id
        saveConfiguration()
    }

    func selectGGUFModel(_ path: String) {
        if let index = apiConfigs.firstIndex(where: { $0.id == selectedConfigID && $0.provider == "本地 GGUF 模型" }) {
            apiConfigs[index].model = path
        } else {
            let config = APIConfig(name: (path as NSString).lastPathComponent,
                provider: "本地 GGUF 模型", apiURL: "", model: path)
            apiConfigs.append(config)
            selectedConfigID = config.id
        }
        openModelSettings()
        saveConfiguration()
    }

    func agentOptions(for config: APIConfig) -> AgentModelOptions {
        let custom = !(config.agentCommand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if var options = agentOptionsByConfig[config.id] {
            if !options.modelEfforts.isEmpty {
                options.efforts = options.modelEfforts[config.model] ?? []
            } else if options.effortModel != nil, options.effortModel != config.model {
                options.efforts = []
            }
            return options
        }
        if !custom, let agent = agents.first(where: { $0.name == config.agentName }), agent.execKind != nil {
            let cache = try? Data(contentsOf: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/models_cache.json"))
            var options = AgentLaunchOptions.builtinOptions(agentName: agent.name, cacheData: agent.name == "Codex" ? cache : nil)
            if !options.modelEfforts.isEmpty { options.efforts = options.modelEfforts[config.model] ?? [] }
            return options
        }
        return agentOptionsByConfig[config.id] ?? AgentModelOptions()
    }

    func acpLaunch(for target: RefactorTarget) throws -> AgentACPLaunch {
        let fullAccess = target.permissionPolicy == "自动允许"
        if !target.command.isEmpty {
            let parts = AgentDiscovery.splitCommand(target.command)
            guard let first = parts.first else { throw APIClientError.other("自定义智能体命令为空") }
            let executable = first.contains("/") ? first : (ProcessRunner.which(first) ?? first)
            let basename = (first as NSString).lastPathComponent
            let entry = AgentDiscovery.catalog.first { $0.binaries.contains(basename) || $0.adapterBinary == basename }
            let name = entry?.name ?? "自定义 ACP"
            var arguments = Array(parts.dropFirst())
            if fullAccess, ["Gemini CLI", "Qwen Code"].contains(name), !arguments.contains("--approval-mode") {
                arguments += ["--approval-mode", "yolo"]
            }
            if fullAccess, name == "Crush", !arguments.contains("--yolo") { arguments += ["--yolo"] }
            return AgentACPLaunch(executable: executable, arguments: arguments,
                environment: AgentLaunchOptions.environment(agentName: name, fullAccess: fullAccess))
        }
        guard let agent = target.agent, agent.hasTransport else { throw APIClientError.other("请先选择可用的智能体") }
        return AgentACPLaunch(executable: agent.adapterPath ?? agent.cliPath ?? "",
            arguments: agent.adapterPath != nil ? [] : AgentLaunchOptions.acpArguments(agent: agent, fullAccess: fullAccess),
            environment: AgentLaunchOptions.environment(agentName: agent.name, fullAccess: fullAccess))
    }

    func queryAgentOptions(_ config: APIConfig) async {
        guard !isRunning, !agentOptionsLoading.contains(config.id) else { return }
        agentOptionsLoading.insert(config.id)
        agentOptionsStatus[config.id] = "正在读取智能体提供的模型与档位…"
        defer { agentOptionsLoading.remove(config.id) }
        if (config.agentCommand ?? "").isEmpty,
           let agent = agents.first(where: { $0.name == config.agentName }), agent.execKind != nil, agent.execKind != "codex" {
            agentOptionsByConfig[config.id] = agentOptions(for: config)
            agentOptionsStatus[config.id] = "已读取本机选项；也可填写模型 ID，留空沿用智能体配置。可用性由已登录的服务决定。"
            return
        }
        do {
            let target = RefactorTarget(config: config, agent: agents.first { $0.name == config.agentName },
                command: config.agentCommand ?? "", llamaCLI: llamaCLIPath, ggufFiles: ggufFiles)
            let codex = (config.agentCommand ?? "").isEmpty && target.agent?.execKind == "codex"
            let launch: AgentACPLaunch
            if codex, let executable = target.agent?.cliPath {
                launch = AgentACPLaunch(executable: executable, arguments: ["app-server"], environment: ProcessRunner.augmentedEnvironment())
            } else { launch = try acpLaunch(for: target) }
            // Metadata sessions receive no task prompt and no filesystem grants.
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agent-metadata-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let client = ACPClient(cwd: directory.path, filesystemAccess: false) { _, _ in false }
            let deadline = Task {
                do { try await Task.sleep(for: .seconds(15)); await client.shutdown() } catch {}
            }
            defer { deadline.cancel() }
            do {
                _ = try await client.start(executable: launch.executable, arguments: launch.arguments, environment: launch.environment)
                let options = try await (codex ? client.queryCodexModels() : client.prepareSession(model: config.model))
                await client.shutdown()
                guard let current = apiConfigs.first(where: { $0.id == config.id }),
                      current.agentName == config.agentName, current.agentCommand == config.agentCommand,
                      current.model == config.model else { return }
                agentOptionsByConfig[config.id] = options
                agentOptionsStatus[config.id] = options.models.isEmpty
                    ? "此智能体未提供模型列表。可使用智能体默认配置；显式模型/档位会在执行前验证。"
                    : "已读取 \(options.models.count) 个模型、\(options.efforts.count) 个推理档位。"
            } catch {
                await client.shutdown()
                throw error
            }
        } catch { agentOptionsStatus[config.id] = "读取失败：\(error.localizedDescription)" }
    }
}
