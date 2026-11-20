import SwiftUI
import ConfutionCore

/// Separate, preview-only workflow. Never hands index candidates to ChangeStore.
struct StagedRefactorView: View {
    let root: URL
    let path: String
    @State private var providers: [ProviderConfiguration] = []
    @State private var providerID: UUID?
    @State private var approval: StagedSourceConsent?
    @State private var candidate: StagedCandidate?
    @State private var status = "仅对所选索引全文生成候选；不改写索引或工作树。"
    @State private var busy = false
    @State private var operation: Task<Void, Never>?
    @State private var requestID = UUID()
    @State private var gate = StagedCandidateGate()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("暂存候选服务商", selection: $providerID) {
                Text("选择已保存服务").tag(Optional<UUID>.none)
                ForEach(providers) { Text($0.name).tag(Optional($0.id)) }
            }.disabled(busy)
            HStack {
                Button("审阅暂存源码发送…") { prepare() }.disabled(busy || providerID == nil)
                if busy { ProgressView().controlSize(.small); Button("取消") { cancel() } }
            }
            Text(status).font(.caption).foregroundStyle(.secondary)
            if let candidate {
                Text("暂存候选 · blob \(candidate.objectID)").font(.caption)
                HSplitView {
                    code("索引原文", candidate.original)
                    code("AI 候选（未验证）", candidate.replacement)
                }.frame(height: 180)
            }
        }
        .task {
            do { providers = try await ProviderStore(file: settingsFile).load() }
            catch { status = "无法读取服务配置。" }
        }
        .onDisappear { cancel() }
        .sheet(item: $approval) { consent in
            VStack(alignment: .leading, spacing: 12) {
                Text("确认发送暂存源码").font(.title2)
                Text("项目：\(consent.root.path)").textSelection(.enabled)
                Text("路径：\(consent.relativePath)")
                Text("索引对象：\(consent.objectID)").textSelection(.enabled)
                Text("端点：\(consent.provider.baseURL.absoluteString)").textSelection(.enabled)
                Text("模型：\(consent.provider.modelID)")
                Text("发送的是此索引版本全文，不含未暂存修改，可能产生费用。索引变化会阻断执行。仅生成未验证候选，不写入索引或工作树；此入口暂不自动重试、不支持本机文件模型。")
                code("将发送的索引文本", consent.original)
                HStack {
                    Button("取消", role: .cancel) { cancel() }
                    Spacer()
                    Button("确认发送暂存文本") { confirm(consent) }
                }
            }.padding(24).frame(width: 700, height: 500)
        }
    }

    private var settingsFile: URL { URL.applicationSupportDirectory.appending(path: "ConfutionNative/providers.json") }

    private func code(_ title: String, _ data: Data) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.caption.bold())
            ScrollView([.horizontal, .vertical]) {
                Text(String(decoding: data, as: UTF8.self)).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }
    }

    private func prepare() {
        guard !busy, let provider = providers.first(where: { $0.id == providerID }) else { return }
        busy = true
        candidate = nil
        let request = UUID()
        requestID = request
        operation = Task {
            let access = root.startAccessingSecurityScopedResource()
            defer {
                if access { root.stopAccessingSecurityScopedResource() }
                if requestID == request { busy = false; operation = nil }
            }
            do {
                let value = try await gate.prepare(root: root, relativePath: path, provider: provider)
                guard requestID == request, !Task.isCancelled else { await gate.discard(id: value.id); return }
                approval = value
            } catch { if requestID == request { status = "索引内容不可读、非文本或已变化；未发送。" } }
        }
    }

    private func confirm(_ consent: StagedSourceConsent) {
        guard !busy, approval?.id == consent.id else { return }
        approval = nil
        busy = true
        let request = UUID()
        requestID = request
        operation = Task {
            let access = root.startAccessingSecurityScopedResource()
            defer {
                if access { root.stopAccessingSecurityScopedResource() }
                if requestID == request { busy = false; operation = nil }
            }
            do {
                let saved = try await ProviderStore(file: settingsFile).load()
                guard saved.contains(consent.provider) else { throw ProviderError.invalidConfiguration }
                let secret = try await KeychainCredentialStore().read(providerID: consent.provider.id)
                try Task.checkCancellation()
                let value = try await gate.confirm(id: consent.id, backend: HTTPModelBackend(provider: consent.provider, credential: secret))
                try Task.checkCancellation()
                guard requestID == request else { return }
                candidate = value
                status = "暂存候选已生成。语法/类型/构建/行为未验证；没有应用入口，不修改未暂存内容。"
            } catch {
                await gate.discard(id: consent.id)
                if requestID == request { status = "暂存生成停止或失败；未修改索引或工作树。" }
            }
        }
    }

    private func cancel() {
        requestID = UUID()
        operation?.cancel(); operation = nil
        if let id = approval?.id { Task { await gate.discard(id: id) } }
        approval = nil; busy = false; candidate = nil
        status = "已取消；未修改索引或工作树。"
    }
}
