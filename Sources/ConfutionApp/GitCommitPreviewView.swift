import SwiftUI
import ConfutionCore

/// An explicit, pinned historical source. Never substitutes current file bytes.
struct GitCommitPreviewView: View {
    let root: URL
    @State private var revision = "HEAD"
    @State private var baseRevision = "HEAD~1"
    @State private var changes: [GitBaselineEntry] = []
    @State private var baselineID: String?
    @State private var path = ""
    @State private var blob: GitCommitBlob?
    @State private var message = "输入提交/分支/标签和项目相对路径。解析后固定提交 ID；不 checkout、不联网、不写入项目。"
    @State private var request = UUID()
    @State private var operation: Task<Void, Never>?
    @State private var busy = false
    @State private var report: GitBaselineReport?
    @State private var difference: SourceTextDiffResult?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("提交、分支或标签", text: $revision).disabled(busy)
            TextField("比较基准提交", text: $baseRevision).disabled(busy)
            Button("列出基准 → 目标提交差异") { compare() }.disabled(busy)
            if baselineID != nil {
                Button("检查变更文件类型（最多 200 项）") { inspect() }.disabled(busy)
                Text("每侧最多 1 MiB、总读取预算 32 MiB；超限或缺失对象明确报告，不下载、不发送。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let report {
                ScrollView {
                    LazyVStack(alignment: .leading) {
                        ForEach(report.items) { item in
                            Text("\(classificationLabel(item.classification)) · \(item.entry.path)").font(.caption).textSelection(.enabled)
                        }
                    }
                }.frame(maxHeight: 120)
            }
            if let baselineID {
                Text("固定基准：\(baselineID)").font(.caption).textSelection(.enabled)
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(changes) { entry in
                            HStack {
                                Text(entry.change).monospaced()
                                Button(entry.path) { path = entry.path }
                                    .disabled(!entry.canReadTargetBlob)
                                if ["000000", "100644", "100755"].contains(entry.originalMode),
                                   ["000000", "100644", "100755"].contains(entry.targetMode) {
                                    Button("Diff") { showDifference(entry.path) }.disabled(busy)
                                }
                                if !entry.canReadTargetBlob { Text("删除/子模块/符号链接：仅报告").font(.caption) }
                            }
                        }
                    }
                }.frame(maxHeight: 100)
            }
            TextField("项目相对文件路径", text: $path).disabled(busy)
            HStack {
                Button("读取并固定提交版本") { load() }.disabled(busy || path.isEmpty)
                if busy { ProgressView().controlSize(.small); Button("取消") { cancel() } }
            }
            Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            if let difference {
                switch difference {
                case .text(let text):
                    Text("全文统一 Diff（差异中段按删除/新增展示，非最小编辑；不应用）").font(.caption)
                    ScrollView([.horizontal, .vertical]) {
                        Text(text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }.frame(height: 180)
                case .binary: Text("二进制或非 UTF-8：仅报告，不生成文本 Diff，不发送。")
                case .unchanged: Text("文本字节未变化；请检查文件模式变化。")
                }
            }
            if let blob {
                Text("固定提交：\(blob.commitID)").font(.caption).textSelection(.enabled)
                ScrollView([.horizontal, .vertical]) {
                    Text(String(decoding: blob.data, as: UTF8.self)).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }.frame(height: 150)
                StagedRefactorView(root: root, path: blob.relativePath, commitID: blob.commitID)
                    .id(blob.commitID + "/" + blob.relativePath)
            }
        }
        .onChange(of: revision) { _, _ in invalidate() }
        .onChange(of: baseRevision) { _, _ in invalidate() }
        .onChange(of: path) { _, _ in cancel(); blob = nil; difference = nil }
        .onDisappear { cancel() }
    }

    private func invalidate() { cancel(); blob = nil; difference = nil; changes = []; baselineID = nil; pinnedTarget = nil; report = nil }
    private func cancel() { request = UUID(); operation?.cancel(); operation = nil; busy = false }
    private func load() {
        cancel()
        let token = UUID()
        request = token
        let revision = revision
        let path = path
        let fixedTarget = pinnedTarget
        busy = true
        blob = nil
        difference = nil
        operation = Task {
            let access = root.startAccessingSecurityScopedResource()
            defer {
                if access { root.stopAccessingSecurityScopedResource() }
                if request == token { busy = false; operation = nil }
            }
            do {
                let reader = GitCommitReader()
                let commit: String
                if let fixedTarget { commit = fixedTarget }
                else { commit = try await reader.resolve(root: root, revision: revision) }
                let value = try await reader.read(root: root, commitID: commit, relativePath: path)
                let attributes = try await reader.attributes(root: root, commitID: commit, relativePath: path)
                try Task.checkCancellation()
                guard request == token else { return }
                guard GitLFSPointer.inspect(value.data) == .notPointer else {
                    message = "所选对象为 LFS 指针或不支持的指针格式；不是实际源码，未读取资源、未发送。"
                    return
                }
                guard !value.data.contains(0), String(data: value.data, encoding: .utf8) != nil else {
                    message = "提交对象不是支持的 UTF-8 文本；未显示、未发送。"
                    return
                }
                blob = value
                message = "历史 blob \(value.objectID) · \(value.data.count) 字节。filter=\(attributes.filter)，encoding=\(attributes.workingTreeEncoding)，eol=\(attributes.endOfLine)。固定提交属性仍可能受仓库 info/attributes 覆盖；未执行转换。仅生成候选，不是工作树应用。"
            } catch {
                if request == token, !Task.isCancelled { message = "无法读取本机提交对象：请检查提交、路径、普通文件类型和大小。不会 fetch 缺失对象。" }
            }
        }
    }

    private func compare() {
        invalidate()
        let token = UUID()
        request = token
        let base = baseRevision
        let target = revision
        busy = true
        operation = Task {
            let access = root.startAccessingSecurityScopedResource()
            defer {
                if access { root.stopAccessingSecurityScopedResource() }
                if request == token { busy = false; operation = nil }
            }
            do {
                let reader = GitCommitReader()
                let baseID = try await reader.resolve(root: root, revision: base)
                let targetID = try await reader.resolve(root: root, revision: target)
                let value = try await reader.changes(root: root, baseCommitID: baseID, targetCommitID: targetID)
                try Task.checkCancellation()
                guard request == token else { return }
                // Replace symbolic target with its immutable ID. Updating the
                // text would invoke onChange and discard the result, so keep
                // the pinned ID separately for subsequent object reads.
                pinnedTarget = targetID
                baselineID = baseID
                changes = value
                message = "目标提交：\(targetID) · \(value.count) 项；不检测重命名相似度。选择路径后读取目标 blob；二进制仅报告，不发送。"
            } catch {
                if request == token, !Task.isCancelled { message = "基准查询失败；未 fetch、未执行 diff 驱动、未写入项目。" }
            }
        }
    }

    @State private var pinnedTarget: String?

    private func classificationLabel(_ value: GitBlobClassification) -> String {
        switch value {
        case .text: "UTF-8 文本"
        case .binary: "二进制/非 UTF-8"
        case .oversized: "超限（未完整读取）"
        case .unsupported: "符号链接/子模块（不读取）"
        case .unavailable: "对象不可用（未 fetch）"
        case .lfsPointer: "LFS 指针（未读取实际资源，不发送）"
        }
    }

    private func inspect() {
        guard let base = baselineID, let target = pinnedTarget else { return }
        cancel()
        let token = UUID()
        request = token
        busy = true
        report = nil
        operation = Task {
            let access = root.startAccessingSecurityScopedResource()
            defer {
                if access { root.stopAccessingSecurityScopedResource() }
                if request == token { busy = false; operation = nil }
            }
            do {
                let value = try await GitCommitReader().report(root: root, baseCommitID: base, targetCommitID: target)
                try Task.checkCancellation()
                guard request == token else { return }
                report = value
                message = "已检查 \(value.items.count) 项的两侧对象；分类不代表语法或构建验证。"
            } catch {
                if request == token, !Task.isCancelled { message = "批量检查失败或超过文件数/总读取预算；未发布部分报告。请缩小项目范围。" }
            }
        }
    }

    private func showDifference(_ selectedPath: String) {
        guard let base = baselineID, let target = pinnedTarget else { return }
        cancel()
        let token = UUID()
        request = token
        busy = true
        blob = nil
        difference = nil
        operation = Task {
            let access = root.startAccessingSecurityScopedResource()
            defer {
                if access { root.stopAccessingSecurityScopedResource() }
                if request == token { busy = false; operation = nil }
            }
            do {
                let value = try await GitCommitReader().difference(root: root, baseCommitID: base, targetCommitID: target, relativePath: selectedPath)
                try Task.checkCancellation()
                guard request == token else { return }
                difference = value
                message = "\(selectedPath) · 固定基准 \(base) → \(target)；两侧各最多 1 MiB。"
            } catch {
                if request == token, !Task.isCancelled { message = "Diff 无法读取或超限；未执行外部驱动、未写入项目。" }
            }
        }
    }
}
