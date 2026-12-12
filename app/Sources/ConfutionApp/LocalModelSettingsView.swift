import SwiftUI

struct LocalModelSettingsView: View {
    @Bindable var app: AppState
    var body: some View {
        Panel(title: "本机模型（GGUF / Ollama / LM Studio）") {
            HStack(spacing: 8) {
                Text("llama-cli").font(.system(size: 12))
                DarkField(text: $app.llamaCLIPath, placeholder: "未检测到 llama-cli，可点右侧选择可执行文件路径")
                BlueButton(title: "选择…", width: 70) {
                    if let p = app.pickFile() { app.llamaCLIPath = p }
                }
            }
            ResponsiveToolbar {
                HStack(spacing: 8) {
                    BlueButton(title: "扫描本机模型") { Task { await app.scanLocalModels() } }
                    BlueButton(title: "检测本地端点") { app.probeLocalEndpoints() }
                }
            } trailing: {
                Text(app.localEndpointStatus).font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if app.ggufFiles.isEmpty {
                Text("未在 ~/.lmstudio/models、LM Studio 应用支持目录、~/.ollama/models、~/.cache/huggingface/hub 发现 .gguf 文件。已用 GGUF 的话可点上方「扫描」或在配置的模型栏填写完整路径。")
                    .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(app.ggufFiles.prefix(8), id: \.self) { path in
                        Button {
                            app.selectGGUFModel(path)
                        } label: {
                            Label((path as NSString).lastPathComponent, systemImage: "cube")
                                .font(.system(size: 11.5, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                Text("选择模型后会打开对应的 GGUF 配置；其他服务配置保持原样。")
                    .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
            }
        }
    }
}

