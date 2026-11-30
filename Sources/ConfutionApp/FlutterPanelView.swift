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
    @State private var checks = FlutterCheckModel()
    @State private var acceptsExecutionRisk = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Flutter 项目候选").font(.title2)
            Text("仅识别受限的 block-YAML pubspec 配置，不是完整 YAML 校验。只选择 lib/test/integration_test 下 Dart，按已知 generated 目录及 .g.dart/.freezed.dart 后缀排除；不能识别全部生成代码。不运行 pub get、Flutter 构建或项目脚本。可选的 analyze/test 需单独审阅并确认受信任执行，仅作用于原始源码的私有副本。")
                .font(.caption).foregroundStyle(.secondary)
            Button("检查 pubspec 并限定 Dart 范围") { Task { await inspect() } }.disabled(checking)
            Text(status).textSelection(.enabled)
            if let context {
                Text("包：\(context.packageName) · \(context.snapshot.files.count) 个 Dart 文件").font(.headline)
                GroupBox("私有副本 Flutter 检查（可选）") {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Flutter 可执行文件绝对路径（不搜索 PATH）", text: $checks.executablePath).disabled(checks.busy)
                        HStack {
                            Toggle("analyze", isOn: $checks.runsAnalyze)
                            Toggle("test", isOn: $checks.runsTest)
                        }.disabled(checks.busy)
                        Button("审阅执行…") { acceptsExecutionRisk = false; Task { await checks.prepare(context) } }
                            .disabled(checks.busy || checks.consent != nil)
                        if checks.busy { ProgressView().controlSize(.small) }
                        Text(checks.status).font(.caption).textSelection(.enabled)
                        Text("使用 --no-pub，不运行 pub get；这不是离线或沙盒保证。仅检查审阅时的原始源码，不叠加 AI 候选；只管理直接子进程。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                RefactorPanelView(snapshot: context.snapshot, changeStore: changeStore, sourceContextCheck: {
                    guard try context.manifestIsCurrent() else { throw FlutterProjectError.invalidManifest }
                })
                    .id(context.manifestSHA256)
            } else { Spacer() }
        }.padding()
        .onChange(of: snapshot) { _, _ in generation = UUID(); context = nil; checking = false; checks.reset(); status = "项目快照已改变，请重新检查。" }
        .onDisappear { generation = UUID(); context = nil; checking = false; checks.reset() }
        .sheet(item: Binding(get: { checks.consent }, set: { if $0 == nil, !checks.busy, checks.consent != nil { checks.reset() } })) { consent in
            VStack(alignment: .leading, spacing: 10) {
                Text("确认执行 Flutter 检查").font(.title2)
                Text("可执行文件：\(consent.executable.path)").textSelection(.enabled)
                Text("项目：\(consent.root.path)").textSelection(.enabled)
                Text("检查：\(consent.checks.contains(.analyze) ? "analyze " : "")\(consent.checks.contains(.test) ? "test" : "")")
                Text("pubspec SHA-256：\(consent.manifestSHA256)").font(.caption).textSelection(.enabled)
                Text("复制到私有目录的源码 \(consent.originalSHA256ByPath.count) 个；执行前复核可执行文件与项目根身份。").font(.caption)
                Text(consent.executionWarning).font(.caption).foregroundStyle(.orange)
                Text("受信任的工具和测试可以访问网络、下载 SDK 资源或写入私有副本以外的位置；--no-pub 不是离线保证，取消后后代进程可能继续运行。").font(.caption)
                Toggle("我信任此 Flutter 工具与项目测试，并接受上述执行风险", isOn: $acceptsExecutionRisk)
                HStack {
                    Button("取消", role: .cancel) { checks.reset() }
                    Spacer()
                    Button("确认执行") { Task { await checks.confirm(consent, acknowledgesRisk: acceptsExecutionRisk) } }
                        .disabled(!acceptsExecutionRisk || checks.busy)
                }
            }.padding(24).frame(width: 640)
        }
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
