import SwiftUI
import ConfutionCore

struct WeightedRoutingView: View {
    let model: RefactorPanelModel
    let snapshot: ProjectSnapshot

    var body: some View {
        @Bindable var model = model
        DisclosureGroup("多服务权重分配（可选，须单独确认每个目标）") {
            Text("0 表示不参与。按权重预先分配排序后的文件，每个文件仅一个目标；失败不转发。当前顺序执行；开启保存检查点时每个目标一个检查点，续作时填写全部 UUID 并勾选相同服务，剩余文件仍发往原目标。")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(model.providers) { provider in
                Stepper("\(provider.name) · \(provider.modelID)：\(model.providerWeights[provider.id, default: 0])",
                    value: Binding(get: { model.providerWeights[provider.id, default: 0] },
                                   set: { model.providerWeights[provider.id] = $0 }), in: 0...100)
            }
            Button(model.resumeCheckpointText.isEmpty ? "审阅各目标文件分配…" : "审阅多目标检查点续作…") { Task { await model.prepareWeighted(snapshot) } }
                .disabled(model.resumeCheckpointText.isEmpty && model.paths.isEmpty)
        }.disabled(model.busy || model.isApplying)
            .sheet(item: $model.weightedConsent, onDismiss: { model.discardWeighted() }) { approval in
                WeightedRoutingConsentSheet(approval: approval, cancel: { model.discardWeighted() },
                    confirm: { model.confirmWeighted(approval) })
            }
    }
}

private struct WeightedRoutingConsentSheet: View {
    let approval: WeightedSourceConsent
    let cancel: () -> Void
    let confirm: () -> Void
    @State private var accepts = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("确认多目标源码传输").font(.title2)
            Text(approval.snapshot.root.path).textSelection(.enabled)
            Text("以下目标将收到各自列出的完整文件，可能产生费用。不自动切换目标；每文件输入/输出 1 MiB，候选共 32 MiB。失败前的请求无法撤回。")
            ProtectionSummary(protection: approval.protection)
            ChunkingSummary(chunking: approval.chunking)
            if !approval.checkpointIDs.isEmpty {
                Text("续作 \(approval.checkpointIDs.count) 个目标检查点：已恢复候选 \(approval.restoredCandidates.count) 个，只发送下列剩余文件，每个文件仍发往原目标。").font(.caption)
            } else if approval.saveCheckpoint {
                Text("将为每个目标保存一个本机检查点（含生成的源码候选），发送前全部创建。").font(.caption)
            }
            ScrollView {
                ForEach(approval.assignments, id: \.provider.id) { assignment in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(assignment.provider.name).font(.headline)
                        Text(assignment.provider.baseURL.absoluteString).textSelection(.enabled)
                        Text("模型：\(assignment.provider.modelID)")
                        Text("并发上限 \(assignment.provider.schedulingPolicy.maxConcurrent)；最小间隔 \(assignment.provider.schedulingPolicy.minimumInterval) 秒。临时失败最多重试 3 次；不跨目标。")
                            .font(.caption)
                        ForEach(assignment.paths, id: \.self) { Text($0).font(.system(.caption, design: .monospaced)) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 12)
                }
            }
            Toggle("同意向上述每个端点和模型发送其列出的源码，理解费用与隐私风险。", isOn: $accepts)
            HStack {
                Button("取消", role: .cancel, action: cancel)
                Spacer()
                Button("确认并生成候选", action: confirm).disabled(!accepts)
            }
        }.padding(24).frame(width: 760, height: 600)
    }
}
