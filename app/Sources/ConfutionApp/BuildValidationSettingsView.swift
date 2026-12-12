import AppKit
import SwiftUI

struct BuildValidationSettingsView: View {
    @Binding var settings: BuildValidationSettings
    var disabled = false

    var body: some View {
        Panel(title: "编译验证") {
            Toggle("查找工程并执行完整编译验证", isOn: $settings.performsBuildValidation)
                .toggleStyle(.switch)
                .font(.system(size: 12.5))
            Text("默认与原版一致：尝试完整编译，找不到工程时跳过并继续；跳过不代表构建通过。")
                .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if !settings.performsBuildValidation {
                Text("已关闭工程查找和构建；生成结果可审阅和应用，但不代表代码能编译通过。")
                    .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                Toggle("找不到工程时阻止接受候选", isOn: $settings.requireBuild)
                    .toggleStyle(.checkbox).font(.system(size: 12))
                Text("自动寻找源码所在的 Xcode 工程或 Swift Package；多个工程时请指定。找到工程但编译失败时仍会拒绝候选。")
                    .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                field("工程或清单", text: $settings.projectPath, prompt: "自动寻找 .xcworkspace、.xcodeproj 或 Package.swift") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = true
                    panel.allowsMultipleSelection = false
                    panel.treatsFilePackagesAsDirectories = false
                    panel.message = "选择工作区、Xcode 工程、Package.swift 或 Swift 包目录"
                    if panel.runModal() == .OK, let url = panel.url { settings.projectPath = url.path }
                }
                field("方案", text: $settings.scheme, prompt: "自动选择 Scheme")
                field("构建目标", text: $settings.destination, prompt: "自动检测平台，例如 generic/platform=iOS Simulator")
                DisclosureGroup("自定义构建") {
                    VStack(alignment: .leading, spacing: 8) {
                        field("工作目录", text: $settings.workingDirectory, prompt: "默认使用工程目录") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.allowsMultipleSelection = false
                            if panel.runModal() == .OK, let url = panel.url { settings.workingDirectory = url.path }
                        }
                        field("构建命令", text: $settings.customCommand, prompt: "留空使用 xcodebuild / swift build")
                        Text("填写后替代自动构建，命令在上述工作目录运行，退出码 0 表示通过。")
                            .font(.system(size: 11.5)).foregroundStyle(Color.cfSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }.padding(.top, 6)
                }.font(.system(size: 12.5))
            }.disabled(!settings.performsBuildValidation)
        }
        .disabled(disabled)
    }

    private func field(_ title: String, text: Binding<String>, prompt: String,
                       browse: (() -> Void)? = nil) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).frame(width: 72, alignment: .leading)
            TextField(prompt, text: text).textFieldStyle(.roundedBorder)
                .font(.system(size: 12)).frame(minWidth: 0)
            if let browse {
                Button("浏览", action: browse).controlSize(.small)
            }
        }
    }
}
