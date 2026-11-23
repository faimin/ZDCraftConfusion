import SwiftUI
import ConfutionCore

/// Keeps Flutter scope independent from native files in the project snapshot.
struct FlutterPanelView: View {
    let snapshot: ProjectSnapshot
    let changeStore: ChangeStore
    @State private var context: FlutterProject?
    @State private var status = "请显式检查 pubspec 与 Dart 范围。"
    @State private var checking = false
    @State private var generation = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Flutter 项目候选").font(.title2)
            Text("仅识别受限的 block-YAML pubspec 配置，不是完整 YAML 校验。只选择 lib/test/integration_test 下 Dart，按已知 generated 目录及 .g.dart/.freezed.dart 后缀排除；不能识别全部生成代码。不运行 pub get、Flutter 构建或项目脚本。Dart 分析和行为验收尚未接入。")
                .font(.caption).foregroundStyle(.secondary)
            Button("检查 pubspec 并限定 Dart 范围") { Task { await inspect() } }.disabled(checking)
            Text(status).textSelection(.enabled)
            if let context {
                Text("包：\(context.packageName) · \(context.snapshot.files.count) 个 Dart 文件").font(.headline)
                RefactorPanelView(snapshot: context.snapshot, changeStore: changeStore, sourceContextCheck: {
                    guard try context.manifestIsCurrent() else { throw FlutterProjectError.invalidManifest }
                })
                    .id(context.manifestSHA256)
            } else { Spacer() }
        }.padding()
        .onChange(of: snapshot) { _, _ in generation = UUID(); context = nil; checking = false; status = "项目快照已改变，请重新检查。" }
        .onDisappear { generation = UUID(); context = nil; checking = false }
    }

    private func inspect() async {
        checking = true; context = nil
        let request = UUID(); generation = request
        defer { if generation == request { checking = false } }
        let snapshot = snapshot
        let access = snapshot.root.startAccessingSecurityScopedResource()
        defer { if access { snapshot.root.stopAccessingSecurityScopedResource() } }
        do {
            let value = try await Task.detached { try FlutterProject.inspect(snapshot: snapshot) }.value
            guard generation == request, !Task.isCancelled else { return }
            context = value
            status = "配置已识别；源码仍需单独确认发送。配置识别不代表依赖已安装、Dart 分析或构建通过。"
        } catch { if generation == request { status = "无法识别：pubspec 缺失、无效、包含不支持 YAML 形式或不可读取；未发送源码。" } }
    }
}
