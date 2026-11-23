import SwiftUI
import ConfutionCore

@MainActor @Observable final class ProviderSettingsModel {
    var providers: [ProviderConfiguration] = []
    var selectedID: UUID?
    var name = ""
    var kind: ProviderKind = .openAI
    var endpoint = "https://api.openai.com/v1"
    var modelID = ""
    var maxConcurrent = 1
    var minimumInterval = 0.0
    var secret = ""
    var status = "仅显式连接；不会读取或发送项目源码。"
    var discovered: [ModelDescriptor] = []
    var busy = false
    var saving = false
    private var operation: Task<Void, Never>?
    private var generation = UUID()
    private let credentials = KeychainCredentialStore()
    private let manager: ProviderManager

    init() {
        manager = ProviderManager(store: ProviderStore(file: URL.applicationSupportDirectory.appending(path: "ConfutionNative/providers.json")), credentials: credentials)
    }

    func load() async {
        do { providers = try await manager.load() }
        catch { status = "无法读取配置；原文件未覆盖。" }
    }

    func edit(_ provider: ProviderConfiguration?) {
        guard !saving else { return }
        cancel()
        selectedID = provider?.id
        name = provider?.name ?? ""
        kind = provider?.kind ?? .openAI
        endpoint = provider?.baseURL.absoluteString ?? "https://api.openai.com/v1"
        modelID = provider?.modelID ?? ""
        maxConcurrent = provider?.schedulingPolicy.maxConcurrent ?? 1
        minimumInterval = provider?.schedulingPolicy.minimumInterval ?? 0
        secret = ""
        discovered = []
        status = "密钥不回填；空白保留已有密钥，改变端点或协议将使用新的凭据身份。"
    }

    func save() async {
        guard !busy else { return }
        busy = true
        saving = true
        let token = UUID()
        generation = token
        defer { if generation == token { busy = false; saving = false } }
        guard let url = URL(string: endpoint) else { status = "端点无效。"; return }
        let provider = ProviderConfiguration(id: selectedID ?? UUID(), name: name, kind: kind, baseURL: url, modelID: modelID,
            scheduling: .init(maxConcurrent: maxConcurrent, minimumInterval: minimumInterval))
        do {
            let saved = try await manager.save(provider, replacementCredential: secret.isEmpty ? nil : secret)
            guard generation == token else { return }
            selectedID = saved.id
            secret = ""
            providers = try await manager.load()
            status = "已保存；尚未连接或验证生成。"
        } catch { status = "保存失败：请检查配置与钥匙串权限。密钥和配置可能部分更新，请重试。" }
    }

    func connect(generate: Bool) {
        guard !busy, let provider = providers.first(where: { $0.id == selectedID }),
              provider.name == name, provider.kind == kind, provider.baseURL.absoluteString == endpoint,
               provider.modelID == modelID, provider.schedulingPolicy == .init(maxConcurrent: maxConcurrent, minimumInterval: minimumInterval), secret.isEmpty else {
            status = "请先保存当前配置，再连接。"; return
        }
        busy = true
        let token = UUID()
        generation = token
        status = generate ? "正在发送固定合成提示词，不包含项目源码…" : "正在查询模型列表…"
        operation = Task {
            defer { if generation == token { busy = false; operation = nil } }
            do {
                let secret = try await credentials.read(providerID: provider.id)
                try Task.checkCancellation()
                let backend = ScheduledModelBackend(backend: HTTPModelBackend(provider: provider, credential: secret),
                    providerID: provider.id, policy: provider.schedulingPolicy)
                if generate {
                    var count = 0
                    var finished = false
                    for try await event in backend.generate(.init(modelID: provider.modelID, systemPrompt: "Connection test. Reply briefly.", input: "Reply with OK.")) {
                        try Task.checkCancellation()
                        if case .text(let text) = event { count += text.utf8.count }
                        if event == .finished { finished = true }
                    }
                    guard generation == token else { return }
                    status = finished && count > 0 ? "合成提示词生成已验证（\(count) 字节）；不代表重构结果已验证。" : "未收到有效文本。"
                } else {
                    let models = try await backend.listModels()
                    try Task.checkCancellation()
                    guard generation == token else { return }
                    discovered = models
                    status = "发现 \(models.count) 个模型；尚未验证生成能力。"
                }
            } catch {
                if generation == token { status = Task.isCancelled ? "已取消连接。" : "连接失败：检查端点、模型、凭据或服务状态。" }
            }
        }
    }

    func cancel() {
        guard !saving else { return }
        generation = UUID()
        operation?.cancel()
        operation = nil
        busy = false
        status = "已取消连接。"
    }
}

struct ProviderSettingsView: View {
    @State private var model = ProviderSettingsModel()

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack {
                List(model.providers) { provider in
                    Button(provider.name) { model.edit(provider) }.disabled(model.busy)
                }
                Button("新增服务") { model.edit(nil) }.disabled(model.busy)
            }.frame(minWidth: 150, idealWidth: 180, maxWidth: 240)
            Form {
                Section("服务商配置") {
                    TextField("名称", text: $model.name)
                    Picker("协议", selection: $model.kind) {
                        ForEach(ProviderKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    TextField("API 基础 URL（含版本路径）", text: $model.endpoint)
                    TextField("模型 ID", text: $model.modelID)
                    Stepper("共享并发上限：\(model.maxConcurrent)", value: $model.maxConcurrent, in: 1...8)
                    Stepper("请求最小间隔：\(model.minimumInterval, specifier: "%.1f") 秒", value: $model.minimumInterval, in: 0...60, step: 0.5)
                    Text("同一配置的连接验证、工作树及暂存/历史生成共享进程内队列；重试重新排队。单次文件队列仍顺序执行，不自动切换服务。服务要求超过 60 秒时当前请求停止，其它请求仅冷却 60 秒。运行中请勿修改调度设置。")
                        .font(.caption).foregroundStyle(.secondary)
                    SecureField("新密钥（留空保留）", text: $model.secret)
                    Text("远端仅 HTTPS；本机允许 loopback HTTP。密钥存入 Keychain。修改端点/协议需重新输入密钥，旧密钥不会转发。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("保存配置") { Task { await model.save() } }
                }.disabled(model.busy)
                Section("显式连接") {
                    Text("查询只发送模型列表请求；验证生成会发送固定测试文本，云端可能计费。不包含项目源码。")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("查询模型") { model.connect(generate: false) }.disabled(model.busy)
                        Button("发送合成提示词验证生成") { model.connect(generate: true) }.disabled(model.busy)
                        if model.busy {
                            if !model.saving { Button("取消") { model.cancel() } }
                            ProgressView().controlSize(.small)
                        }
                    }
                    Text(model.status).textSelection(.enabled)
                    ForEach(model.discovered) { item in
                        LabeledContent(item.name, value: "已发现 · 生成未验证")
                    }
                }
            }.formStyle(.grouped)
        }.padding()
        .task { await model.load() }
        .onDisappear { model.cancel(); model.secret = "" }
    }
}
