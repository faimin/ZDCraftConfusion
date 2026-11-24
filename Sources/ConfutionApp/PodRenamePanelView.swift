import SwiftUI
import ConfutionCore

@MainActor @Observable final class PodRenamePanelModel {
    var oldName = ""
    var newName = ""
    var approval: PodRenameApproval?
    var busy = false
    private var committing = false
    var status = "仅静态本地 Pod 逻辑/模块名改写，不执行 Ruby 或 pod install。"
    private let tool: PodRenameTool
    private var revision = UUID()
    init(store: ChangeStore) { tool = PodRenameTool(store: store) }
    func prepare(root: URL) async {
        guard !busy else { return }
        reset(); busy = true
        let current = revision, old = oldName, new = newName
        defer { if revision == current { busy = false } }
        let access = root.startAccessingSecurityScopedResource()
        defer { if access { root.stopAccessingSecurityScopedResource() } }
        do {
            let item = try await tool.prepare(root: root, oldName: old, newName: new)
            guard revision == current else { await tool.discard(id: item.id); return }
            approval = item
        } catch { if revision == current { status = "未生成：复杂 Ruby、远端/越界路径、重名、未知引用或扫描不完整，需人工处理。" } }
    }
    func confirm(_ item: PodRenameApproval) async {
        guard !busy, approval?.id == item.id else { return }
        busy = true
        committing = true
        defer { busy = false; committing = false; approval = nil }
        let access = item.root.startAccessingSecurityScopedResource()
        defer { if access { item.root.stopAccessingSecurityScopedResource() } }
        do { let id = try await tool.confirm(id: item.id); status = "已备份应用，事务 \(id)。未运行 pod install/工程构建；可在任务与恢复中恢复。" }
        catch { status = "应用停止，可能部分提交；请检查任务与恢复。" }
    }
    func reset() {
        guard !committing else { return }
        revision = UUID()
        busy = false
        if let id = approval?.id { Task { await tool.discard(id: id) } }
        approval = nil
    }
}

struct PodRenamePanelView: View {
    let root: URL
    @State private var model: PodRenamePanelModel
    @State private var acceptsRisk = false
    init(root: URL, store: ChangeStore) { self.root = root; _model = State(initialValue: PodRenamePanelModel(store: store)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("本地 Pod 逻辑／模块重命名").font(.title2)
            Text("仅接受单引号字面量 Podfile/:path 与简化 podspec；更新受支持 import。目录及 podspec 文件名保持不变，远端只读。不执行 Ruby、下载依赖或运行构建；其他引用、复杂配置会阻断，不代表完整 Pod 重命名验收。")
                .font(.caption).foregroundStyle(.secondary)
            TextField("原 Pod 名称", text: $model.oldName)
            TextField("新 Pod 名称", text: $model.newName)
            Button("扫描并审阅变更…") { acceptsRisk = false; Task { await model.prepare(root: root) } }.disabled(model.busy)
            if model.busy { ProgressView() }
            Text(model.status).textSelection(.enabled)
            Spacer()
        }.padding(20)
            .onDisappear { model.reset() }
            .onChange(of: root) { _, _ in model.reset() }
            .sheet(item: $model.approval, onDismiss: { model.reset() }) { item in
                VStack(alignment: .leading, spacing: 12) {
                    Text("审阅 \(item.oldName) → \(item.newName)").font(.title2)
                    Text("本地路径保留：\(item.localPath)")
                    ScrollView {
                        ForEach(item.previews) { preview in
                            DisclosureGroup(preview.relativePath) {
                                Text(diff(preview)).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            }
                        }
                    }
                    Text("应用会在本机持续保留原文和候选的明文备份，用于恢复与版本切换，不会自动清理。")
                        .font(.caption)
                    Toggle("已审阅全部变更，接受明文保留、未构建验证和可恢复非原子提交风险，同意备份应用。", isOn: $acceptsRisk)
                    HStack {
                        Button("取消", role: .cancel) { model.reset() }.disabled(model.busy)
                        Spacer()
                        Button("备份并应用", role: .destructive) { Task { await model.confirm(item) } }.disabled(!acceptsRisk || model.busy)
                    }
                }.padding(24).frame(width: 800, height: 580).interactiveDismissDisabled(model.busy)
            }
    }
    private func diff(_ preview: ChangePreview) -> String {
        if case .text(let text) = try? SourceTextDiff.render(original: preview.original, target: preview.replacement) { return text }
        return "Diff 无法显示"
    }
}
