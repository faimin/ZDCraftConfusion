import SwiftUI

struct SettingsPageView: View {
    @Bindable var app: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("设置").font(.title2.weight(.semibold))
                Spacer()
                Text("更改自动保存").font(.caption).foregroundStyle(Color.cfSecondary)
            }
            Picker("设置类别", selection: $app.settingsTab) {
                ForEach(SettingsTab.allCases, id: \.self) { tab in Text(tab.rawValue).tag(tab) }
            }
            .pickerStyle(.segmented).labelsHidden()
            Group {
                switch app.settingsTab {
                case .models: ModelSettingsView(app: app)
                case .local:
                    ScrollView { LocalModelSettingsView(app: app).padding(.vertical, 4) }
                case .general: generalSettings
                case .about: aboutSettings
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(16)
        .onChange(of: app.apiConfigs) { app.saveConfiguration() }
        .onChange(of: app.llamaCLIPath) { app.saveConfiguration() }
        .onChange(of: app.permissionPolicy) { app.saveConfiguration() }
    }

    private var generalSettings: some View {
        Form {
            SwiftUI.Section("外观") {
                Picker("主题", selection: Binding(get: { app.themeMode }, set: { app.setThemeMode($0) })) {
                    ForEach(AppThemeMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
            SwiftUI.Section {
                Picker("权限请求", selection: $app.permissionPolicy) {
                    ForEach(ConfutionConstants.permissionPolicies, id: \.self) { Text($0).tag($0) }
                }
                .disabled(app.isRunning)
                Text("默认 Full access 自动批准。选择询问时，ACP 工具请求将逐项弹出审批；直连 CLI 在启动前批准整轮 Full access，不能逐次审批工具。系统权限和账号登录仍需在原工具中处理。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("询问仅处理智能体实际发出的请求，不能拦截其内部操作或覆盖自定义命令中已有的免审批设置。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("智能体执行") }
            SwiftUI.Section("配置") {
                LabeledContent("保存位置", value: "本机钥匙串")
                Text("模型、服务地址与档位自动保存。API 密钥不写入日志。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
    }

    private var aboutSettings: some View {
        Form {
            SwiftUI.Section("Code Workbench") {
                LabeledContent("版本", value: ApplicationVersion.display)
                Text("原生 macOS 代码重构与混淆工作台。支持本机智能体、OpenAI 兼容服务以及本机模型。")
                Text("部分复杂规则与原版的运行等价性仍在验证中。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
    }
}

struct ModelSettingsView: View {
    @Bindable var app: AppState

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.width >= 680 {
                HStack(alignment: .top, spacing: 12) {
                    configurationList.frame(width: 210)
                    configurationEditor
                }
            } else {
                VStack(spacing: 12) {
                    configurationList.frame(height: 175)
                    configurationEditor
                }
            }
        }
    }

    private var configurationList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("配置").font(.headline)
                Spacer()
                Menu {
                    ForEach(ConfutionConstants.allProviders, id: \.self) { provider in
                        Button(provider) { app.addModelConfiguration(provider: provider) }
                    }
                } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
                .help("添加模型或智能体配置").accessibilityLabel("添加配置")
                Button(role: .destructive) {
                    if let id = app.selectedConfigID { app.removeConfig(id) }
                } label: { Image(systemName: "minus") }
                .buttonStyle(.borderless)
                .disabled(app.isRunning || app.selectedConfigID == nil)
                .help("移除选中配置").accessibilityLabel("移除选中配置")
            }
            List(selection: $app.selectedConfigID) {
                ForEach(app.apiConfigs) { config in
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: config.isLocalAgentProvider ? "desktopcomputer" : "network")
                            .frame(width: 16).padding(.top, 2).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(config.displayName).font(.callout.weight(.medium)).lineLimit(2)
                            Text(config.isLocalAgentProvider ? (config.agentName ?? "请选择智能体") : config.provider)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Text(app.configStatus(config)).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if app.activeConfigID == config.id {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.cfAccent)
                                .help("任务默认配置").accessibilityLabel("任务默认配置")
                        }
                    }
                    .padding(.vertical, 4).tag(config.id)
                }
            }
            .listStyle(.inset).scrollContentBackground(.hidden)
            Text("选中以编辑；任务使用带勾选标记的配置。")
                .font(.caption2).foregroundStyle(Color.cfSecondary)
        }
        .padding(10)
        .background(Color.cfField, in: RoundedRectangle(cornerRadius: 10))
        .onChange(of: app.selectedConfigID) { app.modelQueryResult = [] }
    }

    @ViewBuilder private var configurationEditor: some View {
        if let id = app.selectedConfigID, let index = app.apiConfigs.firstIndex(where: { $0.id == id }) {
            let snapshot = app.apiConfigs[index]
            ConfigurationEditor(app: app, config: Binding(
                get: { app.apiConfigs.first(where: { $0.id == id }) ?? snapshot },
                set: { value in
                    guard let current = app.apiConfigs.firstIndex(where: { $0.id == id }) else { return }
                    app.apiConfigs[current] = value
                }))
                .id(id)
        } else {
            ContentUnavailableView("添加一个配置", systemImage: "slider.horizontal.3",
                description: Text("使用左侧的加号添加本机智能体或兼容 API 服务。"))
        }
    }
}

private struct ConfigurationEditor: View {
    @Bindable var app: AppState
    @Binding var config: APIConfig

    var body: some View {
        Form {
            SwiftUI.Section {
                TextField("配置名称", text: $config.name)
                // Swift 6.1.2 can crash in IRGen when an actor-isolated method
                // reference is converted to Binding's generic setter closure.
                Picker("服务类型", selection: Binding(get: { config.provider }, set: { provider in
                    changeProvider(provider)
                })) {
                    ForEach(ConfutionConstants.allProviders, id: \.self) { Text($0).tag($0) }
                }
                Toggle("启用此配置", isOn: $config.enabled)
            } header: { Text("配置详情") }

            if config.isLocalAgentProvider { agentEditor } else { apiEditor }

            SwiftUI.Section {
                let issues = app.configIssues(config)
                Label(issues.isEmpty ? "已配置" : issues.joined(separator: "；"),
                      systemImage: issues.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(issues.isEmpty ? Color.cfSecondary : .orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button(app.activeConfigID == config.id ? "已设为任务默认" : "设为任务默认") {
                    app.activateConfig(config.id)
                }
                .disabled(app.isRunning || !issues.isEmpty || app.activeConfigID == config.id)
            } footer: {
                Text("编辑配置不会改变正在执行的任务。可在执行页临时选择其他已配置服务。")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onChange(of: config.model) {
            config.agentEffort = nil
            app.agentOptionsStatus[config.id] = "模型已更改；ACP 智能体可重新读取此模型支持的档位。"
        }
    }

    private func changeProvider(_ provider: String) {
        config.provider = provider
        config.model = ""
        config.agentEffort = nil
        config.apiURL = ConfutionConstants.providerDefaultURLs[provider] ?? ConfutionConstants.extendedDefaultURLs[provider] ?? ""
        app.modelQueryResult = []
    }

    private var agentEditor: some View {
        Group {
            SwiftUI.Section {
                Picker("智能体", selection: Binding(get: { config.agentName ?? "" }, set: {
                    config.agentName = $0; config.agentCommand = ""; config.model = ""; config.agentEffort = nil
                    app.agentOptionsByConfig[config.id] = nil
                })) {
                    Text("请选择智能体…").tag("")
                    ForEach(app.agents) { agent in
                        Text("\(agent.name) · \(agent.isInstalled ? "已安装" : "未安装")")
                            .tag(agent.name).disabled(!agent.isInstalled || !agent.hasTransport)
                    }
                }
                HStack {
                    Button(app.agentsDetecting ? "正在检测…" : "重新检测智能体") { app.redetectAgents() }
                        .disabled(app.agentsDetecting)
                    if app.agentsDetecting { ProgressView().controlSize(.small) }
                }
                Text(app.agentsStatusText).font(.caption).foregroundStyle(.secondary)
                LabeledContent("权限请求", value: app.permissionPolicy)
                Text("在“通用”中更改权限策略。ACP 支持逐次审批；直连 CLI 在启动前授权整轮。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("本机智能体") } footer: {
                Text("沿用智能体的登录与服务配置，无需在这里填写 API Key。")
            }

            SwiftUI.Section {
                let options = app.agentOptions(for: config)
                Picker("选择模型", selection: $config.model) {
                    Text("智能体默认").tag("")
                    ForEach(options.models) { Text($0.name).tag($0.id) }
                    if !config.model.isEmpty, !options.models.contains(where: { $0.id == config.model }) {
                        Text(config.model).tag(config.model)
                    }
                }
                TextField("模型 ID（可留空）", text: $config.model, prompt: Text("沿用智能体默认模型"))
                Picker("推理档位", selection: Binding(get: { config.agentEffort ?? "" }, set: { config.agentEffort = $0.isEmpty ? nil : $0 })) {
                    Text("智能体默认").tag("")
                    ForEach(options.efforts) { Text($0.name).tag($0.id) }
                    if let effort = config.agentEffort, !effort.isEmpty, !options.efforts.contains(where: { $0.id == effort }) {
                        Text(effort).tag(effort)
                    }
                }
                HStack {
                    Button("读取可用模型与档位") { let snapshot = config; Task { await app.queryAgentOptions(snapshot) } }
                        .disabled(app.isRunning || app.agentOptionsLoading.contains(config.id))
                    if app.agentOptionsLoading.contains(config.id) { ProgressView().controlSize(.small) }
                }
                if let status = app.agentOptionsStatus[config.id] {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            } header: { Text("模型与推理") } footer: {
                Text("留空沿用智能体设置。更换模型后档位恢复默认，可重新读取该模型支持的选项；不支持的显式选择会显示错误。")
            }

            SwiftUI.Section {
                Stepper("同时处理文件：\(config.concurrentLimit)", value: $config.concurrentLimit,
                    in: ConfutionConstants.concurrentLimitRange)
            } header: { Text("文件并行") } footer: {
                Text("每个文件使用独立会话；同一文件的代码块依次处理，完整构建验证依次进行。运行中的任务沿用开始时的配置。")
            }

            SwiftUI.Section {
                DisclosureGroup("自定义 ACP 命令") {
                    TextField("完整命令", text: Binding(get: { config.agentCommand ?? "" }, set: {
                        config.agentCommand = $0; app.agentOptionsByConfig[config.id] = nil
                    }), prompt: Text("例如 opencode acp"))
                    Text("填写后覆盖此配置的智能体入口；模型和档位通过 ACP 会话设置。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var apiEditor: some View {
        Group {
            SwiftUI.Section("连接") {
                TextField("API 地址", text: $config.apiURL, prompt: Text("https://…"))
                if config.needsAPIKey { SecureField("API Key", text: $config.apiKey) }
                TextField("模型 ID", text: $config.model)
                if !app.modelQueryResult.isEmpty {
                    Picker("已发现模型", selection: $config.model) {
                        Text(config.model.isEmpty ? "请选择…" : config.model).tag(config.model)
                        ForEach(app.modelQueryResult.filter { $0 != config.model }, id: \.self) { Text($0).tag($0) }
                    }
                }
                if config.provider != "本地 GGUF 模型" {
                    Button("查询模型") { app.queryModels() }
                }
            }
            SwiftUI.Section {
                DisclosureGroup("请求设置") {
                    Stepper("最大输入 Token：\(config.maxInputTokens)", value: $config.maxInputTokens,
                        in: ConfutionConstants.apiDialogMaxInputTokensRange, step: 1000)
                    Stepper("最大输出 Token：\(config.maxOutputTokens)", value: $config.maxOutputTokens,
                        in: ConfutionConstants.apiDialogMaxOutputTokensRange, step: 1000)
                    Stepper("超时：\(config.timeout) 秒", value: $config.timeout, in: 1...3600)
                    Stepper("并发数：\(config.concurrentLimit)", value: $config.concurrentLimit, in: ConfutionConstants.concurrentLimitRange)
                    Stepper("每分钟请求：\(config.rateLimit)", value: $config.rateLimit, in: 1...10000)
                    Toggle("多模态", isOn: $config.multimodal)
                }
            }
        }
    }
}
