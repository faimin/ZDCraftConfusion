import AppKit
import SwiftUI

private struct CandidateReviewSnapshot: Identifiable {
    let id = UUID()
    let candidates: [String: String]
    let root: String
}

struct CandidateResultsPanel: View {
    @Bindable var app: AppState
    @State private var review: CandidateReviewSnapshot?
    @State private var showsBuildSettings = false

    var body: some View {
        Panel(title: "候选结果") {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { actions; Spacer(minLength: 0) }
                VStack(alignment: .leading, spacing: 8) { actions }
            }
            Text(app.candidateBuildStatus)
                .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                .lineLimit(3).textSelection(.enabled)
            Text(app.buildSettings.performsBuildValidation
                ? "预览并勾选文件后应用；按编译设置验证，覆盖前保留备份。"
                : "完整编译验证已关闭；预览并勾选文件后应用，覆盖前核对原文并保留备份。")
                .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if !app.candidateOutputUseMainDirectory {
                Text("写入导出目录：\(app.candidateOutputDirectory.isEmpty ? "尚未选择，请先打开编译设置" : app.candidateOutputDirectory)")
                    .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            }
        }
        .sheet(item: $review) { snapshot in
            CandidateReviewView(candidates: snapshot.candidates, root: snapshot.root, isRunning: app.isRunning) { paths, originals in
                app.applyReviewedCandidates(paths: paths, expectedCandidates: snapshot.candidates, originals: originals)
            }
        }
        .sheet(isPresented: $showsBuildSettings) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("编译验证设置").font(.headline)
                    Spacer()
                    Button("完成") { app.saveConfiguration(); showsBuildSettings = false }.keyboardShortcut(.cancelAction)
                }
                BuildValidationSettingsView(settings: $app.buildSettings, disabled: app.isRunning)
                Panel(title: "候选写入位置") {
                    Toggle("应用到原源码目录", isOn: $app.candidateOutputUseMainDirectory).toggleStyle(.checkbox)
                    if !app.candidateOutputUseMainDirectory {
                        HStack {
                            DarkField(text: $app.candidateOutputDirectory, placeholder: "选择导出目录，保留源码相对路径")
                            Button("浏览") {
                                if let path = app.pickDirectory(current: app.candidateOutputDirectory) { app.candidateOutputDirectory = path }
                            }
                        }
                    }
                }.disabled(app.isRunning)
            }
            .padding(20).frame(width: 650)
            .background(Color.cfBackground).foregroundStyle(Color.cfText)
        }
    }

    @ViewBuilder private var actions: some View {
        BlueButton(title: "预览差异与应用", disabled: app.isRunning || app.candidates.isEmpty) {
            review = CandidateReviewSnapshot(candidates: app.candidates,
                root: app.candidateSourceRoot.isEmpty ? app.projectPath : app.candidateSourceRoot)
        }
        HStack(spacing: 10) {
            Button("构建验证候选") { app.validateCandidateBuild() }
                .disabled(app.isRunning || app.candidates.isEmpty || !app.buildSettings.performsBuildValidation)
            Button("编译设置…") { showsBuildSettings = true }.disabled(app.isRunning)
        }.controlSize(.small)
        Text("\(app.candidates.count) 个候选").font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
    }
}

struct ExecutionLogPanel: View {
    @Bindable var app: AppState
    @State private var followsOutput = true

    var body: some View {
        Panel(title: "日志输出") {
            HStack {
                Toggle("跟随最新日志", isOn: $followsOutput).toggleStyle(.checkbox)
                Spacer()
                Text(app.executionOutputTruncated ? "仅保留最近 256 KB" : "最多保留 256 KB")
                    .foregroundStyle(Color.cfSecondary)
                Button("清空") { app.clearExecutionLogs() }
            }.font(.system(size: 11.5)).controlSize(.small)
            ExecutionLogView(text: app.executionOutput, followsOutput: followsOutput)
                .frame(minWidth: 0, maxWidth: .infinity).frame(height: 150)
                .background(Color.cfTextBox).clipShape(.rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.cfPanelBorder, lineWidth: 1))
        }
    }
}
