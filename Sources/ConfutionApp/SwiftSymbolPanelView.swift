import SwiftUI
import ConfutionCore

struct SwiftSymbolPanelView: View {
    let snapshot: ProjectSnapshot
    let kind: SwiftSymbolKind
    @State private var model: SwiftSymbolPanelModel

    init(snapshot: ProjectSnapshot, kind: SwiftSymbolKind, changeStore: ChangeStore) {
        self.snapshot = snapshot; self.kind = kind
        _model = State(initialValue: SwiftSymbolPanelModel(changeStore: changeStore))
    }

    var body: some View {
        @Bindable var review = model.review
        VStack(alignment: .leading, spacing: 12) {
            Text(kind == .classes ? "Swift 类符号映射" : "Swift 方法／函数符号映射").font(.title2)
            if kind == .methods {
                Toggle("Objective-C 多参数 selector（Clang；单个自包含 .m）", isOn: $model.useObjectiveC)
                    .disabled(model.busy)
            }
            Text("使用编译器 AST/USR 解析引用，以独立符号身份区分方法重载及不同作用域同名。当前仅独立标准库模块，最多 32 文件/4 MiB；拒绝 imports、宏、动态/协议/公开接口和无法确认的引用。方法保留参数标签。不是通用工程重命名。")
                .font(.caption).foregroundStyle(.secondary)
            TextField("生成前缀（ASCII 标识符）", text: $model.prefix)
            Toggle("复用下方映射（绑定原范围哈希）", isOn: $model.reuseMapping)
            DisclosureGroup("映射 JSON 导入／导出（复制粘贴，不自动保存）") {
                TextEditor(text: $model.mappingJSON).font(.system(.caption, design: .monospaced)).frame(height: 140)
                    .accessibilityLabel("Swift 符号映射 JSON")
            }
            HStack {
                Button("生成编译验证后的候选") { Task { await model.generate(snapshot: snapshot, kind: kind) } }
                    .disabled(model.busy || review.isApplying)
                if model.busy { ProgressView(); Button("取消") { model.reset() } }
                Button("审阅全部候选应用…") { Task { await review.prepareBatchApplication(root: snapshot.root) } }
                    .disabled(model.busy || review.candidates.isEmpty || review.isApplying)
            }
            Text(model.status).textSelection(.enabled)
            Text(review.status).font(.caption)
            List(review.candidates, id: \.replacement.relativePath) { item in
                Button(item.replacement.relativePath) { Task { await review.show(item, root: snapshot.root) } }
            }.frame(minHeight: 80)
            if let preview = review.preview {
                ScrollView([.horizontal, .vertical]) {
                    Text(diff(preview)).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }.frame(minHeight: 150)
            }
        }.padding(20).disabled(review.isApplying)
            .onDisappear { model.reset() }
            .onChange(of: snapshot) { _, _ in model.reset() }
            .onChange(of: kind) { _, _ in model.reset() }
            .onChange(of: model.useObjectiveC) { _, _ in model.reset(); model.mappingJSON = "" }
            .sheet(item: $review.batchApplicationApproval, onDismiss: { review.discardApplication() }) { approval in
                BatchCandidateApplicationSheet(approval: approval, committing: review.isApplying,
                    cancel: { review.discardApplication() },
                    confirm: { Task { await review.confirmBatchApplication(approval, acknowledgesRisk: true) } })
            }
    }

    private func diff(_ preview: ChangePreview) -> String {
        if case .text(let text) = try? SourceTextDiff.render(original: preview.original, target: preview.replacement) { return text }
        return "Diff 无法显示"
    }
}
