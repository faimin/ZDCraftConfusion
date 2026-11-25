import SwiftUI
import UniformTypeIdentifiers
import ConfutionCore

struct VersionSwitchView: View {
    let store: ChangeStore
    var refreshRevision = UUID()
    var didApply: () async -> Void = {}
    @State private var transactions: [UUID] = []
    @State private var gate: VersionSwitchGate?
    @State private var approval: VersionSwitchApproval?
    @State private var busy = false
    @State private var accepts = false
    @State private var choosingRoot = false
    @State private var selectedTransaction: UUID?
    @State private var lifetime = VersionSwitchLifetime()
    @State private var preparation: Task<Void, Never>?
    @State private var authorizedRoot: URL?
    @State private var status = "只重新应用已恢复事务中保存的候选，不请求模型。候选备份以本地明文保存。"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("原文／候选版本切换").font(.headline)
            Text(status).font(.caption)
            Button("刷新已恢复候选版本") { Task { await refresh() } }.disabled(busy)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(transactions, id: \.self) { id in
                        Button("审阅重新应用 \(id.uuidString)") {
                            selectedTransaction = id
                            choosingRoot = true
                        }.disabled(busy).font(.caption.monospaced())
                    }
                }
            }.frame(maxHeight: 180)
            if transactions.count == 1000 {
                Button("下一页已恢复候选") { Task { await refresh(after: transactions.last) } }.disabled(busy)
            }
        }.fileImporter(isPresented: $choosingRoot, allowedContentTypes: [.directory]) { result in
            guard case .success(let root) = result, let id = selectedTransaction else { return }
            preparation?.cancel()
            preparation = Task { await prepare(id: id, root: root) }
        }.sheet(item: $approval, onDismiss: {
            gate = nil
            releaseScope()
        }) { item in
            VStack(alignment: .leading, spacing: 12) {
                Text("确认重新应用保存的候选").font(.title2)
                Text(item.root.path).textSelection(.enabled)
                Text("将创建新的可恢复事务；不代表候选通过工程构建或行为验证。失败可能部分提交，请检查恢复列表。")
                ScrollView {
                    ForEach(item.previews) { preview in
                        DisclosureGroup(preview.relativePath) {
                            Text(VersionSwitchReview(original: preview.original, replacement: preview.replacement).message)
                                .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                }
                Text("将持续保留原文和候选的本地明文备份，不会自动清理。请先确认全部 Diff 可审阅。")
                    .font(.caption)
                Toggle("已审阅全部 Diff，接受明文保留，同意备份并切换至候选版本。", isOn: $accepts)
                HStack {
                    Button("取消", role: .cancel) { approval = nil }.disabled(busy)
                    Spacer()
                    Button("备份并重新应用") {
                        // Keep a separately balanced grant until the operation
                        // completes, even if the containing panel disappears.
                        guard let root = authorizedRoot else { return }
                        let access = root.startAccessingSecurityScopedResource()
                        Task {
                            defer { if access { root.stopAccessingSecurityScopedResource() } }
                            guard let gate else { return }
                            busy = true
                            defer { busy = false; approval = nil }
                            guard item.previews.allSatisfy({ VersionSwitchReview(original: $0.original, replacement: $0.replacement).canConfirm }) else { return }
                            do {
                                let id = try await gate.confirm(id: item.id)
                                status = "已切换，新的恢复事务：\(id)。"
                                await didApply()
                            } catch { status = "切换停止，可能部分提交；请刷新事务列表检查。" }
                        }
                    }.disabled(!accepts || busy || !item.previews.allSatisfy { VersionSwitchReview(original: $0.original, replacement: $0.replacement).canConfirm })
                }
            }.padding(24).frame(width: 760, height: 560).interactiveDismissDisabled(busy)
        }.task(id: refreshRevision) {
            do {
                let ids = try await store.restoredTransactions()
                guard !Task.isCancelled else { return }
                transactions = ids
            } catch is CancellationError { }
            catch { status = "候选版本列表读取失败；现有审阅未改变。" }
        }.onDisappear {
            preparation?.cancel()
            preparation = nil
            approval = nil
            gate = nil
            releaseScope()
            busy = false
        }
    }

    private func prepare(id: UUID, root: URL) async {
        guard !Task.isCancelled else { return }
        busy = true
        releaseScope()
        let access = root.startAccessingSecurityScopedResource()
        let token = lifetime.begin(release: { if access { root.stopAccessingSecurityScopedResource() } })
        authorizedRoot = root
        defer { if lifetime.isCurrent(token) { busy = false; preparation = nil } }
        let controller = VersionSwitchGate(store: store)
        gate = controller
        do {
            accepts = false
            let prepared = try await controller.prepare(transactionID: id, authorizedRoot: root)
            guard lifetime.isCurrent(token), !Task.isCancelled else {
                await controller.discard(id: prepared.id)
                lifetime.finish(token)
                return
            }
            approval = prepared
        } catch {
            guard lifetime.isCurrent(token) else { return }
            busy = false
            preparation = nil
            gate = nil
            releaseScope()
            status = "无法切换：请选择原事务的项目目录；原文、目录身份、候选备份和限额必须匹配。"
        }
    }

    private func releaseScope() {
        lifetime.invalidate()
        authorizedRoot = nil
    }

    private func refresh(after cursor: UUID? = nil) async {
        busy = true
        defer { busy = false }
        do { transactions = try await store.restoredTransactions(after: cursor) }
        catch { transactions = []; status = "无法读取候选版本列表；未修改任何文件。" }
    }

}
