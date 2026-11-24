import SwiftUI
import UniformTypeIdentifiers
import ConfutionCore

struct InstalledModelsView: View {
    @State private var choosingFile = false
    @State private var choosingDirectory = false
    @State private var selectedURL: URL?
    @State private var requestID = UUID()
    @State private var inventory: InstalledModel?
    @State private var status = "选择已有 GGUF 文件或仅供识别的 safetensors 目录。不下载、不复制、不修改缓存。"
    @State private var busy = false
    @State private var choosingRuntime = false
    @State private var runtimeURL: URL?
    @State private var generationTask: Task<Void, Never>?
    @State private var savedModels: [LocalModelConfiguration] = []
    @State private var configurationName = ""
    private let store = LocalModelStore(file: URL.applicationSupportDirectory.appending(path: "ConfutionNative/local-models.json"))

    var body: some View {
        Form {
            Section("本机模型文件 · 只读识别") {
                HStack {
                    Button("选择 GGUF 文件…") { choosingFile = true }.disabled(busy)
                    Button("选择模型目录…") { choosingDirectory = true }.disabled(busy)
                }
                Text(status).textSelection(.enabled)
                if busy { ProgressView("读取有界元数据…") }
            }
            Section("识别结果") {
                if let inventory {
                    LabeledContent("位置", value: inventory.location.path)
                    LabeledContent("格式", value: inventory.format.rawValue)
                    LabeledContent("已找到权重大小", value: ByteCountFormatter.string(fromByteCount: inventory.byteCount, countStyle: .file))
                    if let version = inventory.ggufVersion { LabeledContent("GGUF 版本", value: String(version)) }
                    if let architecture = inventory.architecture { LabeledContent("架构声明（未验证）", value: architecture) }
                    LabeledContent("生成能力", value: "发现不等于可生成；以显式验证结果为准")
                    ForEach(inventory.missingAssets, id: \.self) { Text("缺少：\($0)").foregroundStyle(.orange) }
                    ForEach(inventory.warnings, id: \.self) { Text($0).foregroundStyle(.secondary) }
                } else { Text("尚未识别模型。") }
            }
            Section("使用边界") {
                Text("按当前产品范围不使用 MLX；safetensors 仅只读识别，不支持推理，不执行模型目录中的 Python 代码。GGUF 使用显式选择的已有运行时；Ollama/LM Studio 在服务连接页配置。")
            }
            Section("GGUF · 显式执行本机 llama.cpp CLI") {
                TextField("本机配置名称", text: $configurationName).disabled(busy)
                Button("选择受信任的 llama-cli…") { choosingRuntime = true }.disabled(busy)
                if let runtimeURL { Text(runtimeURL.path).textSelection(.enabled) }
                Text("会执行所选程序并仅发送固定合成提示词。请只选可信的 llama.cpp；离线参数不是网络沙盒。最多 4096 输出 token、8192 上下文，实际内存取决于模型。不下载模型或切换云端。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("本机生成验证（合成文本）") { verifyGeneration() }
                    .disabled(busy || inventory?.format != .gguf || runtimeURL == nil)
                if generationTask != nil { Button("取消推理") { generationTask?.cancel() } }
                Button("保存模型与运行时授权") {
                    Task { await saveConfiguration() }
                }.disabled(busy || inventory?.format != .gguf || runtimeURL == nil || configurationName.isEmpty)
                Text("保存仅记录只读书签，不启动程序；文件或授权失效后需重新选择。")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(savedModels) { configuration in
                    Button("读取配置：\(configuration.name)") {
                        do {
                            let resolved = try configuration.resolve()
                            configurationName = configuration.name
                            runtimeURL = resolved.executable
                            receive(.success(resolved.model))
                        } catch { status = "本机配置书签失效，请重新选择模型与运行时。" }
                    }.disabled(busy)
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data]) { receive($0) }
        .fileImporter(isPresented: $choosingDirectory, allowedContentTypes: [.folder]) { receive($0) }
        .fileImporter(isPresented: $choosingRuntime, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result { runtimeURL = url }
        }
        .onDisappear { generationTask?.cancel() }
        .task {
            do { savedModels = try await store.load() }
            catch { status = "本机配置无法读取；原配置未覆盖。" }
        }
        .task(id: requestID) {
            guard let url = selectedURL else { return }
            let request = requestID
            busy = true
            inventory = nil
            let access = url.startAccessingSecurityScopedResource()
            defer {
                if access { url.stopAccessingSecurityScopedResource() }
                if requestID == request { busy = false }
            }
            do {
                let result = try await InstalledModelInspector().inspect(url)
                try Task.checkCancellation()
                guard requestID == request else { return }
                inventory = result
                status = "只读识别完成；未加载权重或验证生成。"
            } catch {
                if !Task.isCancelled, requestID == request { status = "无法识别：文件格式、元数据、读取权限或目录限额不满足要求。" }
            }
        }
    }

    private func receive(_ result: Result<URL, any Error>) {
        generationTask?.cancel()
        switch result {
        case .success(let url):
            selectedURL = url
            requestID = UUID()
        case .failure: status = "未能获得模型位置。"
        }
    }

    private func verifyGeneration() {
        guard !busy, let selectedURL, let runtimeURL, inventory?.format == .gguf else { return }
        busy = true
        let request = requestID
        status = "执行本机合成提示词验证中…"
        generationTask = Task {
            let modelAccess = selectedURL.startAccessingSecurityScopedResource()
            let runtimeAccess = runtimeURL.startAccessingSecurityScopedResource()
            defer {
                if modelAccess { selectedURL.stopAccessingSecurityScopedResource() }
                if runtimeAccess { runtimeURL.stopAccessingSecurityScopedResource() }
                generationTask = nil
                busy = false
            }
            do {
                let text = try await GGUFModelBackend(model: selectedURL, executable: runtimeURL).generateText(
                    .init(modelID: selectedURL.path, systemPrompt: "Connection test. Reply briefly.", input: "Reply with OK."))
                try Task.checkCancellation()
                let bytes = text.utf8.count
                guard requestID == request else { return }
                status = "此模型/运行时合成生成已完成（\(bytes) 字节）；不代表重构或其他模型已验证。"
            } catch {
                if requestID == request { status = "本机推理未完成：已取消，或格式、运行时参数、资源不兼容。未切换云端。" }
            }
        }
    }

    private func saveConfiguration() async {
        guard !busy, let selectedURL, let runtimeURL else { return }
        busy = true
        defer { busy = false }
        let modelAccess = selectedURL.startAccessingSecurityScopedResource()
        let runtimeAccess = runtimeURL.startAccessingSecurityScopedResource()
        defer {
            if modelAccess { selectedURL.stopAccessingSecurityScopedResource() }
            if runtimeAccess { runtimeURL.stopAccessingSecurityScopedResource() }
        }
        do {
            let item = try LocalModelConfiguration(name: configurationName, model: selectedURL, executable: runtimeURL)
            var models = try await store.load()
            models.append(item)
            try await store.save(models)
            savedModels = models
            status = "已保存本机只读授权；不代表已验证运行时或生成。"
        } catch { status = "无法保存本机配置或书签；原配置未覆盖。" }
    }
}
