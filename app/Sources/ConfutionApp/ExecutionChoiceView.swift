import SwiftUI

/// The same explicit choice at configuration time and beside execution controls.
struct ExecutionChoiceView: View {
    @Bindable var app: AppState
    var showsManageButton = false

    var body: some View {
        Panel(title: "任务使用的模型或智能体") {
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        selectionPicker
                        if showsManageButton { manageButton }
                    }
                    .frame(minWidth: 400)
                    VStack(alignment: .leading, spacing: 8) {
                        selectionPicker
                        if showsManageButton {
                            HStack { Spacer(); manageButton }
                        }
                    }
                }
                if let summary = app.runningTargetSummary, app.isRunning {
                    Label("正在使用：\(summary)", systemImage: "lock.fill")
                        .font(.system(size: 12)).foregroundStyle(Color.cfAccent)
                } else if let config = app.activeConfig() {
                    let issues = app.configIssues(config)
                    Label(issues.isEmpty ? "已配置 · 连接和登录状态将在执行时检查" : issues.joined(separator: "；"),
                          systemImage: issues.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(.system(size: 12))
                        .foregroundStyle(issues.isEmpty ? Color.cfSecondary : Color.orange)
                } else {
                    Text("选择一个已配置的服务后开始任务。待配置或已停用的项目暂不可选。")
                        .font(.system(size: 12)).foregroundStyle(Color.cfSecondary)
                }
                Text("每次任务只使用一个配置；查看或编辑其他配置不会切换选择。")
                    .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var selectionPicker: some View {
        Picker("本次使用", selection: Binding<UUID?>(
            get: { app.activeConfigID },
            set: { _ = app.activateConfig($0) })) {
                Text("请选择配置…").tag(nil as UUID?)
                ForEach(app.apiConfigs) { config in
                    Text("\(config.displayName) · \(config.targetDescription)（\(app.configStatus(config))）")
                        .tag(Optional(config.id))
                        .disabled(!app.configIssues(config).isEmpty)
                }
            }
            .pickerStyle(.menu)
            .disabled(app.isRunning)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(app.activeConfig().map { "\($0.displayName) · \($0.targetDescription)" } ?? "请选择一个已配置的模型或智能体")
            .accessibilityHint("只使用选中的一个配置，编辑其他配置不会切换此选择")
    }

    private var manageButton: some View {
        Button("模型设置…") { app.openModelSettings() }
            .controlSize(.small).fixedSize()
    }
}
