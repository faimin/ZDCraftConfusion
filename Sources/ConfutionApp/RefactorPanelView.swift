import SwiftUI
import ConfutionCore

struct RefactorPanelView: View {
    let snapshot: ProjectSnapshot
    @State private var model = RefactorPanelModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AI 候选生成 · 预览阶段").font(.title2)
            Text("逐文件生成完整替换候选；尚无跨文件语义验证或自动应用。每文件输入/输出 1 MiB，候选总计 32 MiB。")
                .font(.caption).foregroundStyle(.secondary)
            Picker("服务商", selection: $model.providerID) {
                Text("请选择已保存服务").tag(Optional<UUID>.none)
                ForEach(model.providers) { Text($0.name).tag(Optional($0.id)) }
            }.disabled(model.busy)
            HSplitView {
                List(snapshot.files, selection: $model.paths) { file in
                    HStack {
                        Text(file.relativePath)
                        Spacer()
                        Text(file.byteCount.formatted()).foregroundStyle(.secondary)
                    }.tag(file.relativePath)
                }.disabled(model.busy).frame(minWidth: 180, minHeight: 140)
                VStack(alignment: .leading) {
                    Text("候选列表").font(.headline)
                    List(model.candidates, id: \.replacement.relativePath) { candidate in
                        HStack {
                            Button(candidate.replacement.relativePath) {
                                Task { await model.show(candidate, root: snapshot.root) }
                            }
                            Spacer()
                            if let result = model.syntaxResults[candidate.replacement.relativePath] {
                                Text(syntaxLabel(result.status)).font(.caption)
                            }
                            Button("检查语法") { Task { await model.validateSyntax(candidate) } }
                                .disabled(model.busy || model.isValidatingSyntax)
                        }
                    }
                    ForEach(model.failures, id: \.relativePath) { failure in
                        Text("\(failure.relativePath)：\(failure.reason)").font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(minWidth: 180)
            }
            HStack {
                Text("已选 \(model.paths.count) 个文件")
                Button("审阅发送范围…") { Task { await model.prepare(snapshot) } }
                    .disabled(model.busy || model.isValidatingSyntax || model.paths.isEmpty || model.providerID == nil)
                if model.busy { ProgressView().controlSize(.small); Button("取消生成") { model.reset() } }
                if model.isValidatingSyntax { ProgressView("检查语法…"); Button("取消检查") { model.reset() } }
            }
            Text(model.status).font(.callout).textSelection(.enabled)
            if let preview = model.preview {
                Text("\(preview.relativePath) · 构建/行为未验证，不可应用").font(.headline)
                HSplitView {
                    sourcePane("原文", data: preview.original)
                    sourcePane("AI 候选", data: preview.replacement)
                }.frame(minHeight: 180)
            }
        }.padding(20)
        .task { await model.loadProviders() }
        .onDisappear { model.reset() }
        .onChange(of: snapshot) { _, _ in model.reset() }
        .sheet(item: $model.consent) { approval in
            VStack(alignment: .leading, spacing: 12) {
                Text("确认发送项目源码").font(.title2)
                Text("服务：\(approval.provider.name) · \(approval.provider.kind.rawValue)")
                Text("端点：\(approval.provider.baseURL.absoluteString)").textSelection(.enabled)
                Text("模型：\(approval.provider.modelID)")
                Text("项目：\(approval.snapshot.root.path)").textSelection(.enabled)
                Text("以下文件的完整文本将发送到此端点，可能产生费用。请确认有权发送且不包含凭据；不会自动应用返回结果。")
                List(approval.paths, id: \.self) { Text($0) }
                HStack {
                    Button("取消", role: .cancel) { model.reset() }
                    Spacer()
                    Button("确认发送并生成候选") { model.confirm(approval) }
                }
            }.padding(24).frame(width: 660, height: 460)
        }
    }

    private func syntaxLabel(_ status: SyntaxValidationStatus) -> String {
        switch status {
        case .passed: "仅语法通过"
        case .failed: "语法失败"
        case .unsupported: "该语言未支持"
        case .unavailable: "编译器不可用"
        case .timedOut: "检查超时"
        }
    }

    private func sourcePane(_ title: String, data: Data) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.headline)
            ScrollView([.horizontal, .vertical]) {
                Text(String(decoding: data, as: UTF8.self))
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
