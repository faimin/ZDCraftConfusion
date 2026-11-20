import SwiftUI
import ConfutionCore

struct IncrementalPanelView: View {
    let snapshot: ProjectSnapshot
    let changeStore: ChangeStore
    @State private var status: GitProjectStatus?
    @State private var scoped: ProjectSnapshot?
    @State private var errorMessage: String?
    @State private var refreshID = UUID()
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Git 增量 · 当前工作树内容").font(.headline)
                Spacer()
                Button("刷新 Git 状态") { refreshID = UUID() }.disabled(loading)
            }.padding(.horizontal)
            Text("下方工作树候选发送当前扫描的全文；独立暂存/历史提交区域读取各自的 blob，不混用来源。删除、冲突、扫描排除项不进入工作树候选。刷新会清除旧选择与确认。")
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
            if loading { ProgressView("查询 Git 状态…") }
            DisclosureGroup("检查指定提交版本（独立来源，不应用）") {
                GitCommitPreviewView(root: snapshot.root).id(refreshID)
            }.padding(.horizontal)
            if let errorMessage { Text(errorMessage).foregroundStyle(.red).padding() }
            if let status {
                DisclosureGroup("Git 状态（\(status.entries.count) 项，含不可处理项）") {
                    List(status.entries) { entry in
                        HStack {
                            Text(entry.indexStatus + entry.worktreeStatus).monospaced()
                            Text(entry.path)
                            if entry.isDeleted || entry.isConflicted { Text("不可处理").foregroundStyle(.secondary) }
                        }
                    }.frame(height: 100)
                }.padding(.horizontal)
                DisclosureGroup("检查暂存区原始内容（仅预览）") {
                    GitIndexPreviewView(root: snapshot.root, entries: status.entries).id(refreshID)
                }.padding(.horizontal)
            }
            if let scoped {
                RefactorPanelView(snapshot: scoped, changeStore: changeStore).id(refreshID)
            } else { Spacer() }
        }
        .task(id: refreshID) { await refresh() }
        .onChange(of: snapshot) { _, _ in refreshID = UUID() }
    }

    @MainActor private func refresh() async {
        let request = refreshID
        loading = true; scoped = nil; status = nil; errorMessage = nil
        defer { if refreshID == request { loading = false } }
        let access = snapshot.root.startAccessingSecurityScopedResource()
        defer { if access { snapshot.root.stopAccessingSecurityScopedResource() } }
        do {
            let value = try await GitStatusReader().status(projectRoot: snapshot.root)
            try Task.checkCancellation()
            guard refreshID == request else { return }
            scoped = try GitIncrementalScope.snapshot(snapshot, status: value)
            status = value
        } catch GitReadError.unsafeConfiguration {
            if refreshID == request, !Task.isCancelled { errorMessage = "仓库包含 Git 转换过滤器配置；为避免执行外部程序，当前禁止状态查询。" }
        } catch {
            if refreshID == request, !Task.isCancelled { errorMessage = "无法查询 Git 状态；请选择仓库内项目并确认 Git 可用。" }
        }
    }
}
