import SwiftUI
import ConfutionCore

@MainActor @Observable final class PodRenamePanelModel {
    var oldName = "" { didSet { if oldName != oldValue { reset(); pendingSpecRename = nil } } }
    var newName = "" { didSet { if newName != oldValue { reset(); pendingSpecRename = nil } } }
    var approval: PodRenameApproval?
    var useDirectoryMove = false { didSet { if useDirectoryMove != oldValue { reset(); pendingSpecRename = nil } } }
    var moveApproval: PodPathMoveApproval?
    var moveTransaction: UUID?
    var moveRecoveryIDs: [UUID] = []
    var moveRecoveryApproval: PodPathMoveRecovery?
    /// Set after a successful logical rename; CocoaPods still needs `<new>.podspec` under `:path`.
    struct SpecRename: Equatable { let root: URL; let localPath: String; let oldName: String; let newName: String }
    var pendingSpecRename: SpecRename?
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
        reset(); pendingSpecRename = nil; busy = true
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
    func prepareSpecRename(root: URL) async {
        guard !busy, let spec = pendingSpecRename, spec.root.standardizedFileURL == root.standardizedFileURL.resolvingSymlinksInPath() ||
              spec.root.standardizedFileURL == root.standardizedFileURL else { return }
        revision = UUID()
        if let id = moveApproval?.id { Task { await moveTool.discard(id: id) } }
        moveApproval = nil
        busy = true
        let current = revision
        defer { if revision == current { busy = false } }
        let access = root.startAccessingSecurityScopedResource()
        defer { if access { root.stopAccessingSecurityScopedResource() } }
        do {
            let item = try await moveTool.prepareSpecRename(root: root, localPath: spec.localPath, oldName: spec.oldName, newName: spec.newName)
            guard revision == current else { await moveTool.discard(id: item.id); return }
            moveApproval = item
        } catch { if revision == current { status = "无法准备 podspec 重命名：Podfile 或 podspec 已变化、目标文件已存在或路径不受支持。" } }
    }
    func confirmMove(_ item: PodPathMoveApproval, acknowledgesRisk: Bool) async {
        guard acknowledgesRisk, !busy, moveApproval?.id == item.id else { return }
        busy = true; committing = true
        defer { busy = false; committing = false; moveApproval = nil }
        let access = item.root.startAccessingSecurityScopedResource()
        defer { if access { item.root.stopAccessingSecurityScopedResource() } }
        do {
            moveTransaction = try await moveTool.confirm(id: item.id)
            if item.source.hasSuffix(".podspec") {
                pendingSpecRename = nil
                status = "已重命名 podspec 文件（\(item.source) → \(item.destination)）并写入恢复日志；未运行 pod install/工程构建。"
            } else {
                status = "已备份并移动本地 Pod 目录；未运行 pod install/工程构建，可在恢复中恢复。"
            }
        } catch { status = "目录移动停止；未覆盖外部修改，请检查任务与恢复。" }
    }
    func refreshMoveRecovery() async {
        guard !busy else { return }
        busy = true
        let current = revision
        defer { if revision == current { busy = false } }
        do {
            let ids = try await moveTool.pendingTransactions()
            guard revision == current else { return }
            moveRecoveryIDs = ids
        } catch {
            guard revision == current else { return }
            moveRecoveryIDs = []
            status = "移动恢复日志无法读取；未执行恢复。"
        }
    }
    func reviewMoveRecovery(transactionID: UUID, root: URL) async {
        guard !busy else { return }
        reset(); busy = true
        let current = revision
        defer { if revision == current { busy = false } }
        let access = root.startAccessingSecurityScopedResource()
        defer { if access { root.stopAccessingSecurityScopedResource() } }
        do {
            let item = try await moveTool.recovery(transactionID: transactionID, root: root)
            guard revision == current else { return }
            moveRecoveryApproval = item
        } catch { if revision == current { status = "无法审阅：请先打开该移动事务所属的原项目；日志或项目身份可能已变化。" } }
    }
    func confirmMoveRecovery(_ item: PodPathMoveRecovery, acknowledgesRisk: Bool) async {
        guard acknowledgesRisk, !busy, moveRecoveryApproval == item else { return }
        busy = true; committing = true
        defer { busy = false; committing = false; moveRecoveryApproval = nil }
        let access = item.root.startAccessingSecurityScopedResource()
        defer { if access { item.root.stopAccessingSecurityScopedResource() } }
        do {
            let latest = try await moveTool.recovery(transactionID: item.id, root: item.root)
            guard latest.source == item.source, latest.destination == item.destination else { return }
            try await moveTool.restore(transactionID: item.id)
            if moveTransaction == item.id { moveTransaction = nil }
            moveRecoveryIDs = try await moveTool.pendingTransactions()
            status = "已恢复 Pod 目录移动事务 \(item.id)。"
        } catch { status = "移动恢复停止；外部修改或日志冲突未被覆盖。" }
    }
    func confirm(_ item: PodRenameApproval) async {
        guard !busy, approval?.id == item.id else { return }
        busy = true
        committing = true
        defer { busy = false; committing = false; approval = nil }
        let access = item.root.startAccessingSecurityScopedResource()
        defer { if access { item.root.stopAccessingSecurityScopedResource() } }
        do {
            let id = try await tool.confirm(id: item.id)
            pendingSpecRename = .init(root: item.root, localPath: item.localPath, oldName: item.oldName, newName: item.newName)
            status = "已备份应用，事务 \(id)。podspec 文件名仍为 \(item.oldName).podspec，可继续单独审阅重命名。未运行 pod install/工程构建；可在任务与恢复中恢复。"
        }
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
        moveRecoveryApproval = nil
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
                 ? "仅支持项目根内单个本地 Pod 目录移动（相对路径 1–4 级，如 LocalPods/Kit → Vendor/Kit；目标父目录须已存在，不会自动创建），并同步单条字面量 Podfile :path。嵌套路径会绑定源与目标父目录身份，被替换则阻断移动与恢复。保留 podspec 文件名和模块名；不运行 Ruby、pod install、构建或远程依赖操作。事务可恢复，但目录移动与 Podfile 更新不是全目录原子提交。"
                 : "仅接受单引号字面量 Podfile/:path 与简化 podspec；更新受支持 import。目录及 podspec 文件名保持不变（注意：CocoaPods 按 :path 查找“新名称.podspec”，文件名未改时 pod install 会找不到规格，需另行重命名并重新验证），远端只读。不执行 Ruby、下载依赖或运行构建；其他引用、复杂配置会阻断，不代表完整 Pod 重命名验收。")
                .font(.caption).foregroundStyle(.secondary)
            TextField(model.useDirectoryMove ? "原目录（相对项目根）" : "原 Pod 名称", text: $model.oldName)
                .disabled(model.busy)
            TextField(model.useDirectoryMove ? "新目录（相对项目根）" : "新 Pod 名称", text: $model.newName)
                .disabled(model.busy)
            Button("扫描并审阅变更…") { acceptsRisk = false; Task { await model.prepare(root: root) } }.disabled(model.busy)
            if let spec = model.pendingSpecRename {
                Button("审阅 podspec 文件重命名（\(spec.oldName).podspec → \(spec.newName).podspec）…") {
                    acceptsRisk = false; Task { await model.prepareSpecRename(root: root) }
                }.disabled(model.busy)
            }
            if model.busy { ProgressView() }
            Text(model.status).textSelection(.enabled)
            HStack {
                Button("刷新移动恢复") { Task { await model.refreshMoveRecovery() } }
                    .disabled(model.busy)
                if !model.moveRecoveryIDs.isEmpty {
                    Text("待恢复：\(model.moveRecoveryIDs.count)").font(.caption).foregroundStyle(.secondary)
                }
            }
            ScrollView {
                ForEach(model.moveRecoveryIDs, id: \.self) { id in
                    Button("审阅移动恢复 \(id.uuidString)…") {
                        acceptsRisk = false
                        Task { await model.reviewMoveRecovery(transactionID: id, root: root) }
                    }.disabled(model.busy)
                }
            }
            Spacer()
        }.padding(20)
            .onDisappear { model.reset() }
            .onChange(of: root) { _, _ in model.reset() }
            .sheet(item: $model.moveRecoveryApproval, onDismiss: { model.reset() }) { item in
                VStack(alignment: .leading, spacing: 12) {
                    Text("审阅 Pod 移动恢复").font(.title2)
                    Text("事务：\(item.id.uuidString)").textSelection(.enabled)
                    Text("项目：\(item.root.path)").textSelection(.enabled)
                    Text("恢复方向：\(item.destination) → \(item.source)")
                    Text("恢复原 Podfile :path 与目录位置，不运行 pod install。完整目录清单与文件内容会重新验证；外部修改会阻断，非原子操作中断后可能需要重试。日志明文保留。")
                    Toggle("已核对项目、事务与方向，同意恢复。", isOn: $acceptsRisk)
                    HStack {
                        Button("取消", role: .cancel) { model.reset() }.disabled(model.busy)
                        Spacer()
                        Button("确认恢复", role: .destructive) {
                            Task { await model.confirmMoveRecovery(item, acknowledgesRisk: acceptsRisk) }
                        }.disabled(!acceptsRisk || model.busy)
                    }
                }.padding(24).frame(width: 720, height: 360).interactiveDismissDisabled(model.busy)
            }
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
                    Text(item.source.hasSuffix(".podspec") ? "审阅 podspec 文件重命名：\(item.source) → \(item.destination)" : "审阅目录移动：\(item.source) → \(item.destination)").font(.title2)
                    Text(item.source.hasSuffix(".podspec")
                         ? "仅重命名文件，内容不变（下方显示无差异）；Podfile 与 s.name 须已是新名称。逻辑重命名事务需单独恢复；恢复顺序由你决定。"
                         : "仅 Podfile :path 改变；目录内容按冻结清单验证。podspec 文件名和模块名不变。")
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
