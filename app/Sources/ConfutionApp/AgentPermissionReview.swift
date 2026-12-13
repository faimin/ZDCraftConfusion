import SwiftUI

struct AgentPermissionReview: View {
    @Bindable var app: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let request = app.permissionRequests.first {
                Label("智能体请求权限", systemImage: "hand.raised.fill")
                    .font(.title2.weight(.semibold))
                Text(request.title).font(.headline).textSelection(.enabled)
                Text("等待处理 \(app.permissionRequests.count) 项 · 允许仅适用于当前请求")
                    .font(.caption).foregroundStyle(.secondary)
                ScrollView([.horizontal, .vertical]) {
                    Text(request.detail.isEmpty ? "智能体未提供额外说明。" : request.detail)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(minHeight: 100, maxHeight: 280)
                HStack {
                    Button("停止任务", role: .destructive) { app.stopRun() }
                    Spacer()
                    Button("拒绝") { app.answerPermission(false, requestID: request.id) }
                        .keyboardShortcut(.cancelAction)
                    Button("允许本次") { app.answerPermission(true, requestID: request.id) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(24).frame(width: 560)
        .interactiveDismissDisabled()
    }
}
