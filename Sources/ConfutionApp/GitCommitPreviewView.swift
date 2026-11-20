import SwiftUI
import ConfutionCore

/// An explicit, pinned historical source. Never substitutes current file bytes.
struct GitCommitPreviewView: View {
    let root: URL
    @State private var revision = "HEAD"
    @State private var path = ""
    @State private var blob: GitCommitBlob?
    @State private var message = "输入提交/分支/标签和项目相对路径。解析后固定提交 ID；不 checkout、不联网、不写入项目。"
    @State private var request = UUID()
    @State private var operation: Task<Void, Never>?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("提交、分支或标签", text: $revision).disabled(busy)
            TextField("项目相对文件路径", text: $path).disabled(busy)
            HStack {
                Button("读取并固定提交版本") { load() }.disabled(busy || path.isEmpty)
                if busy { ProgressView().controlSize(.small); Button("取消") { cancel() } }
            }
            Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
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
        .onChange(of: path) { _, _ in invalidate() }
        .onDisappear { cancel() }
    }

    private func invalidate() { cancel(); blob = nil }
    private func cancel() { request = UUID(); operation?.cancel(); operation = nil; busy = false }
    private func load() {
        cancel()
        let token = UUID()
        request = token
        let revision = revision
        let path = path
        busy = true
        blob = nil
        operation = Task {
            let access = root.startAccessingSecurityScopedResource()
            defer {
                if access { root.stopAccessingSecurityScopedResource() }
                if request == token { busy = false; operation = nil }
            }
            do {
                let reader = GitCommitReader()
                let commit = try await reader.resolve(root: root, revision: revision)
                let value = try await reader.read(root: root, commitID: commit, relativePath: path)
                try Task.checkCancellation()
                guard request == token else { return }
                guard !value.data.contains(0), String(data: value.data, encoding: .utf8) != nil else {
                    message = "提交对象不是支持的 UTF-8 文本；未显示、未发送。"
                    return
                }
                blob = value
                message = "历史 blob \(value.objectID) · \(value.data.count) 字节。仅针对固定版本生成候选，不是基准 Diff 或工作树应用。"
            } catch {
                if request == token, !Task.isCancelled { message = "无法读取本机提交对象：请检查提交、路径、普通文件类型和大小。不会 fetch 缺失对象。" }
            }
        }
    }
}
