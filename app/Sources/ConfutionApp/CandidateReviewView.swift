import SwiftUI

/// Immutable candidate snapshot. The owner rechecks both candidate contents and
/// these original bytes before applying, so previewing never silently approves
/// a newer result or overwrites an edit made outside the application.
struct CandidateReviewView: View {
    let candidates: [String: String]
    let root: String
    let isRunning: Bool
    let readOnly: Bool
    let onApply: (Set<String>, [String: Data]) -> Void

    private let paths: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var focusedPath: String?
    @State private var previewPath: String?
    @State private var preview: CandidateFilePreview?
    @State private var originalSnapshots: [String: Data] = [:]
    @State private var selectedPaths: Set<String> = []
    @State private var mode: ReviewMode = .difference
    @State private var loading = false
    @State private var errorMessage: String?
    @State private var selectionMessage: String?

    init(candidates: [String: String], root: String, isRunning: Bool, readOnly: Bool = false,
         onApply: @escaping (Set<String>, [String: Data]) -> Void) {
        self.candidates = candidates
        self.root = root
        self.isRunning = isRunning
        self.readOnly = readOnly
        self.onApply = onApply
        let paths = candidates.keys.sorted()
        self.paths = paths
        _focusedPath = State(initialValue: paths.first)
    }

    private enum ReviewMode: String, CaseIterable, Hashable {
        case difference = "差异"
        case original = "原文件"
        case candidate = "候选结果"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(readOnly ? "审阅失败结果" : "审阅候选结果").font(.headline)
                    Text(readOnly ? "校验未通过；结果保留供检查和修复，请留意日志中的还原状态。" : "查看差异后勾选文件，再应用所选结果。")
                        .font(.caption).foregroundStyle(Color.cfSecondary)
                }
                Spacer(minLength: 12)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider()
            HSplitView {
                candidateList.frame(minWidth: 190, idealWidth: 235, maxWidth: 300)
                reviewDetail.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer
        }
        .background(Color.cfBackground)
        .foregroundStyle(Color.cfText)
        .frame(minWidth: 680, idealWidth: 1_000, minHeight: 440, idealHeight: 680)
        .task(id: focusedPath) { await loadFocusedPreview() }
    }

    private var candidateList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(readOnly ? "失败结果" : "候选文件") · \(paths.count)").font(.subheadline).bold().padding(12)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(paths, id: \.self) { path in
                        HStack(alignment: .top, spacing: 6) {
                            if !readOnly {
                            Toggle(isOn: Binding(
                                get: { selectedPaths.contains(path) },
                                set: { setSelected(path, selected: $0) }
                            )) { Text("选择 \(relativePath(path))") }
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                            .disabled(isRunning || (!selectedPaths.contains(path) && (previewPath != path || preview == nil)))
                            .accessibilityLabel("应用 \(relativePath(path))")
                            }
                            Button {
                                focusedPath = path
                            } label: {
                                Text(relativePath(path))
                                    .font(.system(size: 12, design: .monospaced))
                                    .lineLimit(3).truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("预览此文件与原文件的差异")
                        }
                        .padding(10)
                        .background(focusedPath == path ? Color.cfAccent.opacity(0.18) : .clear)
                    }
                }
            }
            if paths.isEmpty {
                Text("暂无候选结果").font(.callout).foregroundStyle(Color.cfSecondary).padding(12)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Color.cfSidebar)
    }

    private var reviewDetail: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(focusedPath.map(relativePath) ?? "选择候选文件")
                .font(.system(size: 12, design: .monospaced)).lineLimit(2)
                .truncationMode(.middle).textSelection(.enabled)
            Picker("预览方式", selection: $mode) {
                ForEach(ReviewMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
            }
            .pickerStyle(.segmented)

            if loading {
                ProgressView("正在读取并比较…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                ContentUnavailableView("无法预览", systemImage: "exclamationmark.triangle",
                    description: Text(errorMessage))
            } else if let preview, previewPath == focusedPath {
                HStack {
                    Label("新增 \(preview.diff.additions) 行", systemImage: "plus")
                        .foregroundStyle(.green)
                    Label("删除 \(preview.diff.deletions) 行", systemImage: "minus")
                        .foregroundStyle(.red)
                    Spacer(minLength: 0)
                    if preview.diff.additions == 0 && preview.diff.deletions == 0 {
                        Text("内容相同").foregroundStyle(Color.cfSecondary)
                    }
                }
                .font(.caption)
                if preview.diff.usedSimplifiedComparison {
                    Text("较大的变化区块采用简化对比；所有原文和候选内容仍完整显示。")
                        .font(.caption).foregroundStyle(Color.cfSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if mode == .difference {
                    Text("行号：左侧为原文件，右侧为候选；+ 新增，− 删除。")
                        .font(.caption).foregroundStyle(Color.cfSecondary)
                    diffContent(preview.diff)
                } else {
                    sourceContent(preview, original: mode == .original)
                }
            } else {
                ContentUnavailableView("选择候选文件", systemImage: "doc.text.magnifyingglass",
                    description: Text("原文件保持不变，应用前可在这里检查每一处修改。"))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var footer: some View {
        Group {
        if readOnly {
            Text("此结果未通过校验，仅供查看；修复后可从失败列表重试。")
                .font(.caption).foregroundStyle(Color.cfSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { reviewSummary; Spacer(minLength: 12); applyButton }
            VStack(alignment: .leading, spacing: 10) {
                reviewSummary
                HStack { Spacer(); applyButton }
            }
        }
        }
        }
        .padding(14)
    }

    private var reviewSummary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("已选 \(selectedPaths.count) / \(paths.count) 个文件").font(.subheadline)
            Text(selectionMessage ?? "应用前会核对原文件；覆盖已有文件时自动备份。")
                .font(.caption).foregroundStyle(selectionMessage == nil ? Color.cfSecondary : .orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var applyButton: some View {
        Button("应用所选结果") {
            onApply(selectedPaths, originalSnapshots)
            dismiss()
        }
        .buttonStyle(.borderedProminent)
        .disabled(isRunning || selectedPaths.isEmpty)
    }

    private func diffContent(_ diff: CandidateDiff) -> some View {
        CandidateCodeView(rows: diff.rows, emptyMessage: "原文件与候选均为空")
            .background(Color.cfTextBox)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.cfPanelBorder))
    }

    private func sourceContent(_ preview: CandidateFilePreview, original: Bool) -> some View {
        CandidateCodeView(rows: original ? preview.originalRows : preview.candidateRows,
            mode: original ? .original : .candidate)
            .background(Color.cfTextBox)
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func relativePath(_ path: String) -> String {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    private func setSelected(_ path: String, selected: Bool) {
        guard !isRunning else { return }
        if !selected {
            selectedPaths.remove(path)
            originalSnapshots.removeValue(forKey: path)
            selectionMessage = nil
            return
        }
        guard focusedPath == path, previewPath == path, let preview else { return }
        // Only selected original snapshots persist across file navigation. Bound
        // their total memory while keeping each individual preview independent.
        let storedBytes = originalSnapshots.values.reduce(0) { $0 + $1.count }
        guard storedBytes + preview.originalData.count <= 32 * 1_024 * 1_024 else {
            selectionMessage = "所选原文超过 32 MiB，请分批审阅和应用。"
            return
        }
        originalSnapshots[path] = preview.originalData
        selectedPaths.insert(path)
        selectionMessage = nil
    }

    private func loadFocusedPreview() async {
        preview = nil
        previewPath = nil
        errorMessage = nil
        guard let path = focusedPath, let candidate = candidates[path] else { return }
        loading = true
        let root = root
        let worker = Task.detached(priority: .userInitiated) {
            try CandidateFilePreview.load(path: path, candidate: candidate, root: root)
        }
        do {
            let loaded = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: { worker.cancel() }
            try Task.checkCancellation()
            guard focusedPath == path else { return }
            preview = loaded
            previewPath = path
            // Reopening a selected file after an external edit invalidates its
            // earlier checkbox. The user must inspect and select it again.
            if let previous = originalSnapshots[path], previous != loaded.originalData {
                selectedPaths.remove(path)
                originalSnapshots.removeValue(forKey: path)
                selectionMessage = "原文件已变化，请重新审阅并勾选。"
            }
            loading = false
        } catch is CancellationError {
            // A newly selected file owns the loading indicator now.
        } catch {
            guard !Task.isCancelled, focusedPath == path else { return }
            errorMessage = error.localizedDescription
            selectedPaths.remove(path)
            originalSnapshots.removeValue(forKey: path)
            loading = false
        }
    }
}

