import SwiftUI
import ConfutionCore

@MainActor @Observable final class PodRenamePanelModel {
    var oldName = ""
    var newName = ""
    var approval: PodRenameApproval?
    var useDirectoryMove = false
    var moveApproval: PodPathMoveApproval?
    var moveTransaction: UUID?
    var moveRecoveryIDs: [UUID] = []
    var busy = false
    private var committing = false
    var status = "仅静态本地 Pod 逻辑/模块名改写，不执行 Ruby 或 pod install。"
    private let tool: PodRenameTool
    private let moveTool: PodPathMoveTool
    private var revision = UUID()
    init(store: ChangeStore) {
        tool = PodRenameTool(store: store)
        moveTool = PodPathMoveTool(storageDirectory: Self.defaultMoveStorage)
    }
    init(store: ChangeStore, moveStorageDirectory: URL) {
        tool = PodRenameTool(store: store)
        moveTool = PodPathMoveTool(storageDirectory: moveStorageDirectory)
    }
    private static var defaultMoveStorage: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Confution/PodMoves")
    }
    func prepare(root: URL) async {
        guard !busy else { return }
        reset(); busy = true
        let current = revision, old = oldName, new = newName
        defer { if revision == current { busy = false } }
        let access = root.startAccessingSecurityScopedResource()
        defer { if access { root.stopAccessingSecurityScopedResource() } }
        do {
            if useDirectoryMove {
                let item = try await moveTool.prepare(root: root, source: old, destination: new)
                guard revision == current else { await moveTool.discard(id: item.id); return }
                moveApproval = item
                return
            }
            let item = try await tool.prepare(root: root, oldName: old, newName: new)
            guard revision == current else { await tool.discard(id: item.id); return }
            approval = item
        } catch { if revision == current { status = "未生成：复杂 Ruby、远端/越界路径、重名、未知引用或扫描不完整，需人工处理。" } }
    }
    func confirmMove(_ item: PodPathMoveApproval, acknowledgesRisk: Bool) async {
        guard acknowledgesRisk, !busy, moveApproval?.id == item.id else { return }
        busy = true; committing = true
        defer { busy = false; committing = false; moveApproval = nil }
        let access = item.root.startAccessingSecurityScopedResource()
        defer { if access { item.root.stopAccessingSecurityScopedResource() } }
        do {
            moveTransaction = try await moveTool.confirm(id: item.id)
            status = "已备份并移动本地 Pod 目录；未运行 pod install/工程构建，可在恢复中恢复。"
        } catch { status = "目录移动停止；未覆盖外部修改，请检查任务与恢复。" }
    }
    func restoreMove(transactionID: UUID) async throws {
        try await moveTool.restore(transactionID: transactionID)
        moveRecoveryIDs = try await moveTool.pendingTransactions()
        moveTransaction = nil
    }
    func refreshMoveRecovery() async {
        do { moveRecoveryIDs = try await moveTool.pendingTransactions() }
        catch { status = "移动恢复日志无法读取；未执行恢复。" }
    }
    func restoreLatestMove() async {
        guard let id = moveRecoveryIDs.first else { return }
        do {
            try await moveTool.restore(transactionID: id)
            moveRecoveryIDs = try await moveTool.pendingTransactions()
            status = "已恢复 Pod 目录移动事务 \(id)。"
        } catch { status = "移动恢复停止；外部修改或日志冲突未被覆盖。" }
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
        if let id = moveApproval?.id { Task { await moveTool.discard(id: id) } }
        approval = nil
        moveApproval = nil
    }
}

struct PodRenamePanelView: View {
    let root: URL
    @State private var model: PodRenamePanelModel
    @State private var acceptsRisk = false
    init(root: URL, store: ChangeStore) { self.root = root; _model = State(initialValue: PodRenamePanelModel(store: store)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.useDirectoryMove ? "本地 Pod 目录移动" : "本地 Pod 逻辑／模块重命名").font(.title2)
            Toggle("移动本地目录（独立审批）", isOn: $model.useDirectoryMove)
                .disabled(model.busy)
            Text(model.useDirectoryMove
                 ? "仅支持项目根下单个本地 Pod 目录移动，并同步单条字面量 Podfile :path。保留 podspec 文件名和模块名；不运行 Ruby、pod install、构建或远程依赖操作。事务可恢复，但目录移动与 Podfile 更新不是全目录原子提交。"
                 : "仅接受单引号字面量 Podfile/:path 与简化 podspec；更新受支持 import。目录及 podspec 文件名保持不变，远端只读。不执行 Ruby、下载依赖或运行构建；其他引用、复杂配置会阻断，不代表完整 Pod 重命名验收。")
                .font(.caption).foregroundStyle(.secondary)
            TextField("原 Pod 名称", text: $model.oldName)
            TextField("新 Pod 名称", text: $model.newName)
            Button("扫描并审阅变更…") { acceptsRisk = false; Task { await model.prepare(root: root) } }.disabled(model.busy)
            if model.busy { ProgressView() }
            Text(model.status).textSelection(.enabled)
            HStack {
                Button("刷新移动恢复") { Task { await model.refreshMoveRecovery() } }
                    .disabled(model.busy)
                if !model.moveRecoveryIDs.isEmpty {
                    Button("恢复最近移动") { Task { await model.restoreLatestMove() } }
                        .disabled(model.busy)
                    Text("待恢复：\(model.moveRecoveryIDs.count)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }.padding(20)
            .onDisappear { model.reset() }
            .onChange(of: root) { _, _ in model.reset() }
            .onChange(of: model.useDirectoryMove) { _, _ in model.reset() }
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
            .sheet(item: $model.moveApproval, onDismiss: { model.reset() }) { item in
                VStack(alignment: .leading, spacing: 12) {
                    Text("审阅目录移动：\(item.source) → \(item.destination)").font(.title2)
                    Text("仅 Podfile :path 改变；目录内容按冻结清单验证。podspec 文件名和模块名不变。")
                    ForEach(item.previews) { preview in
                        DisclosureGroup(preview.relativePath) {
                            Text(diff(preview)).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                    Text("移动前写入恢复日志；应用不会运行 CocoaPods、Ruby、工程脚本或构建。目录移动与 Podfile 更新不是全目录原子操作，外部修改会阻断恢复。")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("已审阅路径变化，接受明文日志、未构建验证和可恢复非原子提交风险。", isOn: $acceptsRisk)
                    HStack {
                        Button("取消", role: .cancel) { model.reset() }.disabled(model.busy)
                        Spacer()
                        Button("备份并移动", role: .destructive) {
                            Task { await model.confirmMove(item, acknowledgesRisk: acceptsRisk) }
                        }.disabled(!acceptsRisk || model.busy)
                    }
                }.padding(24).frame(width: 720, height: 480).interactiveDismissDisabled(model.busy)
            }
    }
    private func diff(_ preview: ChangePreview) -> String {
        if case .text(let text) = try? SourceTextDiff.render(original: preview.original, target: preview.replacement) { return text }
        return "Diff 无法显示"
    }
}
