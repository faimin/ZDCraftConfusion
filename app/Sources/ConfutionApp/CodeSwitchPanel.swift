import SwiftUI

/// File-version switching is distinct from exporting AI candidates to another folder.
struct CodeSwitchPanel: View {
    let root: String
    let isRunning: Bool
    let onLog: (String) -> Void
    let onPerform: (String, [CodeSwitchService.Entry], Set<String>, CodeSwitchService.Direction) -> Void
    @State private var entries: [CodeSwitchService.Entry] = []
    @State private var selected: Set<String> = []
    @State private var direction: CodeSwitchService.Direction = .auto
    @State private var busy = false
    @State private var status = "选择目录后刷新可切换文件"
    @State private var asksToSwitch = false
    @State private var operation: Task<Void, Never>?
    @State private var scanID = UUID()

    var body: some View {
        Panel(title: "备份代码切换") {
            Text("在当前源码与已有备份之间切换，不会重新调用 AI。切换前版本会保留，可再切换回来。")
                .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { controls }
                VStack(alignment: .leading, spacing: 8) { controls }
            }
            HStack {
                Text(status).font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Button("全选") { selected = Set(entries.filter { $0.issue == nil }.map(\.sourcePath)) }
                    .disabled(isRunning || busy || entries.isEmpty)
                Button("取消选择") { selected.removeAll() }.disabled(isRunning || busy || selected.isEmpty)
            }
            .controlSize(.small)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if entries.isEmpty {
                        Text("暂无可切换文件。先生成并应用候选，或选择包含原版 .bak / .tmp 备份的目录。")
                            .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(entries) { entry in
                        Toggle(isOn: Binding(get: { selected.contains(entry.sourcePath) }, set: { value in
                            if value { selected.insert(entry.sourcePath) } else { selected.remove(entry.sourcePath) }
                        })) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.relativePath).font(.system(size: 12, design: .monospaced))
                                    .lineLimit(2).truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(entry.issue ?? (entry.hasBackup ? "可切换到备份版本" : "可恢复切换前版本"))
                                    .font(.system(size: 11)).foregroundStyle(entry.issue == nil ? Color.cfSecondary : .orange)
                                    .fixedSize(horizontal: false, vertical: true)
                                if entry.preservesLegacyHistory {
                                    Text("使用已应用结果的备份；未标记或已修改的旧备份保留")
                                        .font(.system(size: 11)).foregroundStyle(Color.cfSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .toggleStyle(.checkbox)
                        .disabled(isRunning || busy || entry.issue != nil)
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(selected.contains(entry.sourcePath) ? Color.cfAccent.opacity(0.15) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            .frame(height: 150)
            .background(Color.cfTextBox)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.cfPanelBorder, lineWidth: 1))
        }
        .task(id: root) { refresh() }
        .onChange(of: isRunning) { wasRunning, running in
            if wasRunning && !running { refresh() }
        }
        .onDisappear { operation?.cancel() }
        .confirmationDialog("切换所选的 \(selected.count) 个文件？", isPresented: $asksToSwitch, titleVisibility: .visible) {
            Button("执行切换") { execute() }
            Button("取消", role: .cancel) { }
        } message: {
            Text("仅处理勾选文件；存在冲突或扫描后被修改的文件会保留原状。操作：\(directionTitle)")
        }
    }

    @ViewBuilder private var controls: some View {
        Button("刷新可切换文件", systemImage: "arrow.clockwise") { refresh() }
            .disabled(isRunning || busy || root.isEmpty)
        Picker("切换方式", selection: $direction) {
            Text("自动切换").tag(CodeSwitchService.Direction.auto)
            Text("切换到备份").tag(CodeSwitchService.Direction.forward)
            Text("恢复切换前版本").tag(CodeSwitchService.Direction.reverse)
        }
        .pickerStyle(.menu)
        .fixedSize()
        .disabled(isRunning || busy)
        Button("切换所选（\(selected.count)）") { asksToSwitch = true }
            .buttonStyle(.borderedProminent)
            .disabled(isRunning || busy || selected.isEmpty)
        if busy { ProgressView().controlSize(.small) }
    }

    private var directionTitle: String {
        switch direction {
        case .auto: "自动切换"
        case .forward: "切换到备份"
        case .reverse: "恢复切换前版本"
        }
    }

    private func refresh() {
        guard !isRunning else { return }
        operation?.cancel()
        let requestID = UUID()
        scanID = requestID
        let rootSnapshot = root
        entries.removeAll()
        selected.removeAll()
        guard !rootSnapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            busy = false
            status = "请先选择源码目录"; return
        }
        busy = true
        operation = Task { @MainActor in
            defer {
                if scanID == requestID { busy = false; operation = nil }
            }
            let task = Task.detached(priority: .userInitiated) { try CodeSwitchService.scan(root: rootSnapshot) }
            do {
                let result = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
                try Task.checkCancellation()
                guard scanID == requestID else { return }
                entries = result
                status = "共 \(result.count) 个文件"
            } catch is CancellationError { }
            catch {
                guard scanID == requestID else { return }
                status = error.localizedDescription; onLog("⚠️ 代码切换：\(error.localizedDescription)")
            }
        }
    }

    private func execute() {
        guard !busy, !isRunning, !selected.isEmpty else { return }
        status = "正在切换所选的 \(selected.count) 个文件…"
        onPerform(root, entries, selected, direction)
    }
}
