import SwiftUI
import ConfutionCore

/// Separate, preview-only workflow. Never hands index candidates to ChangeStore.
struct StagedRefactorView: View {
    let root: URL
    let path: String
    let commitID: String?
    @State private var providers: [ProviderConfiguration] = []
    @State private var providerID: UUID?
    @State private var approval: StagedSourceConsent?
    @State private var candidate: StagedCandidate?
    @State private var status = "仅对所选对象全文生成候选；不改写索引或工作树。"
    @State private var busy = false
    @State private var operation: Task<Void, Never>?
    @State private var requestID = UUID()
    @State private var gate = StagedCandidateGate()
    @State private var protectedSymbolsText = ""
    @State private var detectsDynamicSurfaces = false
    @State private var chunkBudgetText = ""

    init(root: URL, path: String, commitID: String? = nil) {
        self.root = root
        self.path = path
        self.commitID = commitID
        _gate = State(initialValue: commitID.map { StagedCandidateGate(commitID: $0) } ?? StagedCandidateGate())
    }

    private var sourceLabel: String { commitID == nil ? "暂存" : "提交" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("\(sourceLabel)候选服务商", selection: $providerID) {
                Text("选择已保存服务").tag(Optional<UUID>.none)
                ForEach(providers) { Text($0.name).tag(Optional($0.id)) }
            }.disabled(busy)
            TextField("受保护标识符（可选，逗号或空白分隔）", text: $protectedSymbolsText).disabled(busy)
            Toggle("自动保护动态/公开接口（Swift、Objective-C 词法启发式）", isOn: $detectsDynamicSurfaces).disabled(busy)
            Text("仅附加此对象中实际出现的名称；候选减少任一名称的出现次数即拒绝。词法检查，不是语义证明。")
                .font(.caption).foregroundStyle(.secondary)
            TextField("分块上限（可选，字节）", text: $chunkBudgetText).disabled(busy)
            Text(ChunkingSummary.help).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("审阅\(sourceLabel)源码发送…") { prepare() }.disabled(busy || providerID == nil)
                if busy { ProgressView().controlSize(.small); Button("取消") { cancel() } }
            }
            Text(status).font(.caption).foregroundStyle(.secondary)
            if let candidate {
                Text("\(sourceLabel)候选 · blob \(candidate.objectID)").font(.caption)
                HSplitView {
                    code("\(sourceLabel)原文", candidate.original)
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
                Text("确认发送\(sourceLabel)源码").font(.title2)
                if let commitID = consent.commitID { Text("固定提交：\(commitID)").textSelection(.enabled) }
                Text("项目：\(consent.root.path)").textSelection(.enabled)
                Text("路径：\(consent.relativePath)")
                Text("Blob 对象：\(consent.objectID)").textSelection(.enabled)
                Text("端点：\(consent.provider.baseURL.absoluteString)").textSelection(.enabled)
                Text("模型：\(consent.provider.modelID)")
                ProtectionSummary(protection: consent.protection)
                ChunkingSummary(chunking: consent.chunking)
                Text("原始 Git blob；filter：\(consent.attributes.filter) · encoding：\(consent.attributes.workingTreeEncoding) · eol：\(consent.attributes.endOfLine)")
                    .font(.caption).textSelection(.enabled)
                Text("不会执行 clean/smudge/textconv 或解析、下载 LFS 内容；原始 blob 不等于工作树转换后的文本。确认前会复核上述属性，变化则阻断发送。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("发送的是所选\(sourceLabel)版本全文，不使用工作树文本，可能产生费用。执行前重读所选对象；暂存源变化会阻断执行，提交源固定为上述提交 ID。仅生成未验证候选，不写入索引或工作树；此入口暂不自动重试、不支持本机文件模型。")
                code("将发送的\(sourceLabel)文本", consent.original)
                HStack {
                    Button("取消", role: .cancel) { cancel() }
                    Spacer()
                    Button("确认发送\(sourceLabel)文本") { confirm(consent) }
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
        let protection: RefactorProtection
        do { protection = try RefactorProtection.parse(protectedSymbolsText, detectsDynamicSurfaces: detectsDynamicSurfaces) }
        catch {
            status = "受保护标识符无效：最多 256 个，以逗号或空白分隔，每个为 1–128 字节 ASCII 标识符且不可重复；未发送源码。"
            return
        }
        let chunking: RefactorChunking
        do { chunking = try RefactorChunking.parse(chunkBudgetText) }
        catch {
            status = "分块上限无效：留空表示不分块，或填写 \(RefactorChunking.minimumBytes)–\(RefactorChunking.maximumBytes) 字节；未发送源码。"
            return
        }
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
                let value = try await gate.prepare(root: root, relativePath: path, provider: provider, protection: protection, chunking: chunking)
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
                let value = try await gate.confirm(id: consent.id, backend: ScheduledModelBackend(
                    backend: HTTPModelBackend(provider: consent.provider, credential: secret),
                    providerID: consent.provider.id, policy: consent.provider.schedulingPolicy))
                try Task.checkCancellation()
                guard requestID == request else { return }
                candidate = value
                status = "\(sourceLabel)候选已生成。语法/类型/构建/行为未验证；没有应用入口，不修改未暂存内容。"
            } catch {
                await gate.discard(id: consent.id)
                if requestID == request {
                    if let kind = error as? RefactorFailureKind, kind == .protectedSymbolChanged || kind == .chunkLimit {
                        status = kind.message + "未修改索引或工作树。"
                    } else {
                        status = "暂存生成停止或失败；未修改索引或工作树。"
                    }
                }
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
