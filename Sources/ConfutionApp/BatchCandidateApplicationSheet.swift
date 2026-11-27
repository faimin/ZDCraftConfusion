import SwiftUI
import ConfutionCore

struct BatchCandidateApplicationSheet: View {
    let approval: BatchCandidateApplicationApproval
    let committing: Bool
    var validationDisclosure = "仅逐文件语法通过；跨文件引用、类型、工程构建和行为未验证。先备份后逐项提交；失败可能部分完成，可在任务与恢复中检查及恢复，不是全目录原子写入。"
    let cancel: () -> Void
    let confirm: () -> Void
    @State private var acknowledgesRisk = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("审阅批量应用 · \(approval.previews.count) 文件").font(.title2)
            Text(approval.root.path).textSelection(.enabled)
            Text(validationDisclosure)
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(approval.previews, id: \.relativePath) { preview in
                        DisclosureGroup(preview.relativePath) {
                            HStack(alignment: .top) {
                                code("原文", preview.original)
                                code("将写入", preview.replacement)
                            }
                        }
                    }
                }
            }
            Text("应用会在本机持续保留原文和候选的明文备份，用于恢复与版本切换；不会自动清理。请勿在共享设备上忽略此保留风险。")
                .font(.caption)
            Toggle("我已审阅全部文件，接受未验证的工程/行为风险及明文保留，同意备份后批量写入。", isOn: $acknowledgesRisk)
            HStack {
                Button("取消", role: .cancel, action: cancel).disabled(committing)
                Spacer()
                if committing { ProgressView("正在提交…") }
                Button("确认备份并批量应用", role: .destructive, action: confirm)
                    .disabled(!acknowledgesRisk || committing)
            }
        }.padding(24).frame(minWidth: 700, idealWidth: 860, minHeight: 480, idealHeight: 620)
            .interactiveDismissDisabled(committing)
    }

    private func code(_ title: String, _ data: Data) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.headline)
            Text("SHA-256：\(FileDigest.sha256(data))").font(.caption2).textSelection(.enabled)
            ScrollView(.horizontal) {
                Text(String(decoding: data, as: UTF8.self))
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
