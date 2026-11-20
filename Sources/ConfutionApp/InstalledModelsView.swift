import SwiftUI
import UniformTypeIdentifiers
import ConfutionCore

struct InstalledModelsView: View {
    @State private var choosingFile = false
    @State private var choosingDirectory = false
    @State private var selectedURL: URL?
    @State private var requestID = UUID()
    @State private var inventory: InstalledModel?
    @State private var status = "选择已有 GGUF 文件或 safetensors/MLX 权重目录。不下载、不复制、不修改缓存。"
    @State private var busy = false

    var body: some View {
        Form {
            Section("本机模型文件 · 只读识别") {
                HStack {
                    Button("选择 GGUF 文件…") { choosingFile = true }
                    Button("选择模型目录…") { choosingDirectory = true }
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
                    LabeledContent("生成能力", value: "未验证 · 尚未连接文件推理运行时")
                    ForEach(inventory.missingAssets, id: \.self) { Text("缺少：\($0)").foregroundStyle(.orange) }
                    ForEach(inventory.warnings, id: \.self) { Text($0).foregroundStyle(.secondary) }
                } else { Text("尚未识别模型。") }
            }
            Section("使用边界") {
                Text("此入口目前只识别文件，不会把 safetensors 自动当作 MLX 模型，也不会执行模型目录中的 Python 代码。直接文件推理运行时接入仍在实现；已有 Ollama/LM Studio 可在服务连接页显式配置。")
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data]) { receive($0) }
        .fileImporter(isPresented: $choosingDirectory, allowedContentTypes: [.folder]) { receive($0) }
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
        switch result {
        case .success(let url):
            selectedURL = url
            requestID = UUID()
        case .failure: status = "未能获得模型位置。"
        }
    }
}
