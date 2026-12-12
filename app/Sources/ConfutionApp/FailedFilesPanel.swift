import SwiftUI

private struct FailedResultReview: Identifiable {
    let id = UUID()
    let path: String
    let result: FailedRefactorResult
    let root: String
}

struct FailedFilesPanel: View {
    @Bindable var app: AppState
    @State private var confirmsClear = false
    @State private var review: FailedResultReview?

    var body: some View {
        Panel(title: "编译失败文件管理") {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { refreshAndRetry; retryAllAndClear }
                VStack(alignment: .leading, spacing: 8) { refreshAndRetry; retryAllAndClear }
            }
            HStack {
                Text("失败 \(app.failedFiles.count) 项 · 已选 \(app.selectedFailedFiles.count) 项")
                    .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                Spacer(minLength: 8)
                Button("全选") { app.selectAllFailedFiles() }
                Button("取消选择") { app.deselectFailedFiles() }
            }
            .buttonStyle(.borderless)
            .disabled(app.isRunning || app.failedFiles.isEmpty)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if app.failedFiles.isEmpty {
                        Text("暂无失败文件")
                            .foregroundStyle(Color.cfSecondary).padding(10)
                    }
                    ForEach(app.failedFiles, id: \.self) { path in
                        HStack(alignment: .top, spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { app.selectedFailedFiles.contains(path) },
                            set: { app.setFailedFileSelected(path, selected: $0) }
                        )) {
                            Text(path).font(.system(size: 12, design: .monospaced))
                                .lineLimit(2).truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.checkbox)
                        .disabled(app.isRunning)
                        let absolute = URL(fileURLWithPath: app.failedSourceRoot).appendingPathComponent(path).path
                        if let result = app.failedRefactorResults[absolute] {
                            Button("预览差异") {
                                review = .init(path: absolute, result: result, root: app.failedSourceRoot)
                            }
                            .controlSize(.small).disabled(app.isRunning)
                            .accessibilityLabel("预览 \(path) 的失败结果")
                        }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(app.selectedFailedFiles.contains(path) ? Color.cfAccent.opacity(0.12) : .clear)
                        .accessibilityIdentifier("failed-file-\(path)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 140)
            .background(Color.cfBackground)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.cfPanelBorder))

            Text("校验失败时按原版保留重构结果到 .bak，原文件还原；可预览差异、修复后重试。请求失败或取消时没有可保存的结果。")
                .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if !app.failedFiles.isEmpty && !app.failedSourceRoot.isEmpty {
                Text("所属项目：\(app.failedSourceRoot)")
                    .font(.system(size: 11)).foregroundStyle(Color.cfSecondary)
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            }
        }
        .sheet(item: $review) { snapshot in
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(snapshot.result.detail)
                        .font(.caption).foregroundStyle(Color.cfSecondary)
                        .lineLimit(5).textSelection(.enabled)
                    if let path = snapshot.result.backupPath {
                        Text("保留文件：\(path)")
                            .font(.caption).foregroundStyle(Color.cfSecondary)
                            .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    } else {
                        Text("备份未能写入；当前结果仅保留在本次会话中，清空记录或开始新任务后将移除。")
                            .font(.caption).foregroundStyle(Color.cfSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                Divider()
                CandidateReviewView(candidates: [snapshot.path: snapshot.result.code], root: snapshot.root,
                    isRunning: app.isRunning, readOnly: true) { _, _ in }
            }
            .background(Color.cfBackground).foregroundStyle(Color.cfText)
        }
        .confirmationDialog("清空失败列表？", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("清空失败列表", role: .destructive) { app.clearFailedFiles() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("移除失败记录及会话中的预览内容，保留磁盘备份、原文件和已有候选。")
        }
    }

    private var refreshAndRetry: some View {
        HStack(spacing: 8) {
            BlueButton(title: "刷新失败列表") { app.refreshFailedFiles() }
            BlueButton(title: "重试选中文件", disabled: app.isRunning || app.selectedFailedFiles.isEmpty) {
                app.retrySelectedFailedFiles()
            }
        }
    }

    private var retryAllAndClear: some View {
        HStack(spacing: 8) {
            BlueButton(title: "重试所有失败文件", disabled: app.isRunning || app.failedFiles.isEmpty) {
                app.retryFailedFiles()
            }
            BlueButton(title: "清空失败列表", disabled: app.isRunning || app.failedFiles.isEmpty) {
                confirmsClear = true
            }
        }
    }
}
