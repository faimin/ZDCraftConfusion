import SwiftUI
import ConfutionCore

/// Read-only index inspection, deliberately separate from working-tree AI scope.
struct GitIndexPreviewView: View {
    let root: URL
    let entries: [GitStatusEntry]
    @State private var selectedPath: String?
    @State private var content: String?
    @State private var attributes: GitIndexAttributes?
    @State private var status = "选择已暂存路径读取原始 blob；不发送、不应用，不执行 Git 过滤器。"

    var body: some View {
        VStack(alignment: .leading) {
            Picker("暂存内容预览", selection: $selectedPath) {
                Text("选择索引文件").tag(Optional<String>.none)
                ForEach(entries.filter { ![" ", "?", "!"].contains($0.indexStatus) && !$0.isDeleted && !$0.isConflicted }) {
                    Text($0.path).tag(Optional($0.path))
                }
            }
            Text(status).font(.caption).foregroundStyle(.secondary)
            if let attributes {
                Text("索引属性：filter=\(attributes.filter) · working-tree-encoding=\(attributes.workingTreeEncoding) · eol=\(attributes.endOfLine)")
                    .font(.caption).textSelection(.enabled)
                Text(attributes.requiresConversionReview
                    ? "存在转换属性：下方仍为原始对象字节，不执行过滤器/编码/换行转换。属性查询含仓库 info/attributes 覆盖，不是提交历史属性。"
                    : "未发现活动转换属性；仍仅预览原始对象，不保证与工作区字节相同。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let content {
                ScrollView([.horizontal, .vertical]) {
                    Text(content).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }.frame(height: 150)
                if let path = selectedPath {
                    StagedRefactorView(root: root, path: path).id(path)
                }
            }
        }
        .task(id: selectedPath) {
            content = nil
            attributes = nil
            guard let path = selectedPath else { return }
            let access = root.startAccessingSecurityScopedResource()
            defer { if access { root.stopAccessingSecurityScopedResource() } }
            do {
                let blob = try await GitIndexReader().read(projectRoot: root, relativePath: path)
                let metadata = try? await GitIndexReader().attributes(projectRoot: root, relativePath: path)
                try Task.checkCancellation()
                guard selectedPath == path else { return }
                attributes = metadata
                guard GitLFSPointer.inspect(blob.data) == .notPointer else {
                    status = "LFS 指针（或不支持的指针格式）：不是实际源码，未读取资源、未发送。"
                    return
                }
                guard !blob.data.contains(0), let text = String(data: blob.data, encoding: .utf8) else {
                    status = "索引内容不是受支持的 UTF-8 文本；未显示、未发送。"
                    return
                }
                content = text
                status = "索引 blob \(blob.objectID) · \(blob.data.count) 字节。仅预览，不是下方候选的输入。"
            } catch {
                if !Task.isCancelled, selectedPath == path { status = "无法读取索引：可能已删除、冲突、非普通文件、超限或对象本机缺失。" }
            }
        }
    }
}
