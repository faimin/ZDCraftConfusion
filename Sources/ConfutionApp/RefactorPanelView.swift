import SwiftUI
import ConfutionCore

struct RefactorPanelView: View {
    let snapshot: ProjectSnapshot
    @State private var model: RefactorPanelModel

    init(snapshot: ProjectSnapshot, changeStore: ChangeStore, sourceContextCheck: (@Sendable () throws -> Void)? = nil) {
        self.snapshot = snapshot
        _model = State(initialValue: RefactorPanelModel(sourceContextCheck: sourceContextCheck, changeStore: changeStore))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AI 候选生成 · 预览阶段").font(.title2)
             Text("逐文件生成完整替换候选；尚无跨文件语义验证或自动应用。每文件输入/输出 1 MiB，候选总计 32 MiB。")
                 .font(.caption).foregroundStyle(.secondary)
             if snapshot.files.contains(where: { $0.relativePath.hasSuffix(".dart") }) {
                 TextField("可信 dart 可执行程序绝对路径（仅语法检查）", text: $model.dartExecutablePath)
                     .disabled(model.busy || model.isValidatingSyntax)
                 Text("显式检查会执行所选本机程序。format --output=none 只检查私有临时副本，不运行项目、不下载依赖；不是 analyzer/构建验证。程序必须可信，非网络沙盒。")
                     .font(.caption).foregroundStyle(.secondary)
             }
            Toggle("使用本机 GGUF 文件模型（不调用云端）", isOn: $model.useLocalModel).disabled(model.busy)
            if model.useLocalModel {
                Picker("本机配置", selection: $model.localModelID) {
                    Text("请先在模型页保存本机配置").tag(Optional<UUID>.none)
                    ForEach(model.localModels) { Text($0.name).tag(Optional($0.id)) }
                }.disabled(model.busy)
            } else {
            Picker("服务商", selection: $model.providerID) {
                Text("请选择已保存服务").tag(Optional<UUID>.none)
                ForEach(model.providers) { Text($0.name).tag(Optional($0.id)) }
             }.disabled(model.busy)
             WeightedRoutingView(model: model, snapshot: snapshot)
             }
            Toggle("保存逐文件检查点（生成代码以本地明文保存）", isOn: $model.saveCheckpoint).disabled(model.busy)
            TextField("受保护标识符（可选，逗号或空白分隔，如 delegateDidFinish, MyPublicType）", text: $model.protectedSymbolsText)
                .disabled(model.busy)
            Text("仅向每个文件的提示词附加该文件中实际出现的名称；候选若减少任一名称的出现次数即拒绝。这是词法检查，不是语义证明；修改后需重新审阅发送范围。")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("自动保护动态/公开接口（Swift、Objective-C 词法启发式）", isOn: $model.detectsDynamicSurfaces)
                .disabled(model.busy)
            Text("从每个文件自身识别 @objc/IB/dynamic/public/open/override 声明、#selector、Objective-C 方法与属性等名称，只附加到该文件。不覆盖 Dart、KVC 字符串键、无标记的可选协议方法、Storyboard 引用及运行时拼接名称。")
                .font(.caption).foregroundStyle(.secondary)
            TextField("分块上限（可选，字节；\(RefactorChunking.minimumBytes)–\(RefactorChunking.maximumBytes)）", text: $model.chunkBudgetText)
                .disabled(model.busy)
            Text(ChunkingSummary.help).font(.caption).foregroundStyle(.secondary)
            TextField("恢复检查点 UUID（留空则新建；需选择原范围与原服务）", text: $model.resumeCheckpointText).disabled(model.busy)
            HStack {
                Button("刷新检查点") { Task { await model.refreshCheckpoints() } }.disabled(model.busy || model.loadingCheckpoints)
                Button("查看检查点详情") { Task { await model.inspectCheckpoint() } }.disabled(model.busy || model.resumeCheckpointText.isEmpty)
                Menu("选择已有检查点") {
                    Button("不恢复（新建）") { model.resumeCheckpointText = "" }
                    ForEach(model.checkpointIDs, id: \.self) { id in
                        Button(id.uuidString) { model.resumeCheckpointText = id.uuidString }
                    }
                }.disabled(model.busy)
            }
            Text(model.checkpointListStatus).font(.caption).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(model.checkpointList) { row in
                        Button {
                            Task { await model.selectCheckpoint(row.id) }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(row.projectLabel) · \(row.modelID)")
                                Text("已完成 \(row.completedCount)/\(row.totalCount) · 候选 \(row.candidateBytes) 字节 · \(row.id)").font(.caption)
                            }
                        }.disabled(model.busy || model.isApplying || model.loadingCheckpoints || model.isDeletingCheckpoint)
                    }
                }
            }.frame(maxHeight: 120)
            HStack {
                Button("上一页检查点") { Task { await model.refreshCheckpoints(page: model.checkpointPage - 1) } }
                    .disabled(model.checkpointPage == 0 || model.loadingCheckpoints || model.busy)
                Button("下一页检查点") { Task { await model.refreshCheckpoints(page: model.checkpointPage + 1) } }
                    .disabled((model.checkpointPage + 1) * 20 >= model.checkpointIDs.count || model.loadingCheckpoints || model.busy)
            }
            if let id = model.lastCheckpointID { Text("检查点：\(id)").font(.caption).textSelection(.enabled) }
            if let summary = model.checkpointSummary, summary.id == UUID(uuidString: model.resumeCheckpointText.trimmingCharacters(in: .whitespacesAndNewlines)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("仅记录详情 · 未验证可续作").font(.caption.bold())
                    Text(summary.root.path).textSelection(.enabled)
                    Text("模型：\(summary.provenance.modelID) · 模板：\(summary.provenance.templateVersion)")
                    Text("服务 UUID：\(summary.provenance.providerID)").textSelection(.enabled)
                    Text("已完成 \(summary.completedCount)/\(summary.paths.count) · 候选 \(summary.candidateBytes) 字节")
                    Button("删除此检查点…", role: .destructive) { model.prepareCheckpointDeletion() }
                        .disabled(model.busy || model.isDeletingCheckpoint)
                    DisclosureGroup("原选择范围") {
                        ScrollView { LazyVStack(alignment: .leading) { ForEach(summary.paths, id: \.self) { Text($0) } } }.frame(maxHeight: 100)
                    }
                }.font(.caption)
            }
            Text("恢复仍需重新确认；只处理剩余文件，不恢复语法通过或应用授权。本机检查点绑定所选模型/运行时身份；暂存/历史提交入口尚不支持。")
                .font(.caption).foregroundStyle(.secondary)
            HSplitView {
                List(snapshot.files, selection: $model.paths) { file in
                    HStack {
                        Text(file.relativePath)
                        Spacer()
                        Text(file.byteCount.formatted()).foregroundStyle(.secondary)
                    }.tag(file.relativePath)
                }.disabled(model.busy).frame(minWidth: 180, minHeight: 140)
                VStack(alignment: .leading) {
                    Text("候选列表").font(.headline)
                    List(model.candidates, id: \.replacement.relativePath) { candidate in
                        HStack {
                            Button(candidate.replacement.relativePath) {
                                Task { await model.show(candidate, root: snapshot.root) }
                            }
                            Spacer()
                            if let result = model.syntaxResults[candidate.replacement.relativePath] {
                                Text(syntaxLabel(result.status)).font(.caption)
                            }
                             Button("检查语法") { Task { await model.validateSyntax(candidate) } }
                                 .disabled(model.busy || model.isValidatingSyntax)
                             if let result = model.typecheckResults[candidate.replacement.relativePath] {
                                 Text("单文件类型：\(result.status.rawValue)").font(.caption)
                             }
                             Button("检查单文件类型") { Task { await model.validateTypes(candidate) } }
                                 .disabled(model.busy || model.isValidatingSyntax)
                             if candidate.replacement.relativePath.hasSuffix(".dart") {
                                 Button("分析单文件 Dart") { Task { await model.analyzeDart(candidate) } }
                                     .disabled(model.busy || model.isValidatingSyntax)
                                 if let result = model.dartAnalysisResults[candidate.replacement.relativePath] {
                                     Text("独立分析：\(result.status.rawValue)").font(.caption)
                                 }
                             }
                        }
                    }
                    ForEach(model.failures, id: \.relativePath) { failure in
                        Text("\(failure.relativePath)：\(failure.reason)").font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(minWidth: 180)
            }
            HStack {
                Text("已选 \(model.paths.count) 个文件")
                Button("审阅全部候选应用…") { Task { await model.prepareBatchApplication(root: snapshot.root) } }
                    .disabled(model.busy || model.isApplying || model.isValidatingSyntax || model.candidates.isEmpty)
                Button("审阅发送范围…") { Task { await model.prepare(snapshot) } }
                    .disabled(model.busy || model.isValidatingSyntax || model.paths.isEmpty || (model.useLocalModel ? model.localModelID == nil : model.providerID == nil))
                if model.busy { ProgressView().controlSize(.small); Button("取消生成") { model.reset() } }
                 if model.isValidatingSyntax { ProgressView("检查候选…"); Button("取消检查") { model.reset() } }
            }
             Text(model.status).font(.callout).textSelection(.enabled)
             Button("检查 Swift 扫描范围的跨文件类型") { Task { await model.validateSwiftScope(snapshot) } }
                 .disabled(model.busy || model.isApplying || model.isValidatingSyntax || model.candidates.isEmpty)
             Text("检查整个当前扫描范围并叠加全部候选，最多 200 个 Swift 文件、合计 16 MiB。仅独立标准库模块，不加载项目配置；import、宏、属性等保守拒绝。不是工程构建或行为验证，不替代语法检查或应用确认。")
                 .font(.caption).foregroundStyle(.secondary)
             if let result = model.scopeValidation {
                 DisclosureGroup("Swift 范围类型：\(result.status.rawValue) · \(result.files.count) 文件") {
                     ScrollView {
                         LazyVStack(alignment: .leading) {
                             ForEach(result.files, id: \.relativePath) { file in
                                 Text("\(file.relativePath) · \(file.effectiveSHA256.prefix(16))")
                                     .font(.caption.monospaced()).textSelection(.enabled)
                             }
                         }
                     }.frame(maxHeight: 120)
                 }
             }
             if snapshot.files.contains(where: { $0.relativePath.hasSuffix(".dart") }) {
                 Text("独立 Dart 分析仅支持自包含源码，含依赖指令、ignore 或 @dart 标记保守拒绝（包括注释和字符串）。使用私有配置，不加载项目 analyzer 插件；不是 Flutter 工程验证。取消/超时只回收直接 CLI；SDK 分析子进程可能短暂继续，没有硬内存预算。")
                     .font(.caption).foregroundStyle(.secondary)
             }
             Text("单文件类型检查仅支持自包含的 Swift 标准库代码；含 import、宏、属性标记等保守拒绝（包括注释/字符串中的匹配）。只编译检查私有临时副本，不执行程序；不是工程类型/构建/行为验证，也不替代应用所需的语法检查。")
                 .font(.caption).foregroundStyle(.secondary)
            if let preview = model.preview {
                Text("\(preview.relativePath) · 构建/行为未验证").font(.headline)
                Button("审阅单文件应用…") { Task { await model.prepareApplication(root: snapshot.root) } }
                    .disabled(model.busy || model.isApplying || model.isValidatingSyntax || !["swift", "dart"].contains(URL(fileURLWithPath: preview.relativePath).pathExtension) || model.syntaxResults[preview.relativePath]?.status != .passed)
                HSplitView {
                    sourcePane("原文", data: preview.original)
                    sourcePane("AI 候选", data: preview.replacement)
                }.frame(minHeight: 180)
            }
        }.padding(20)
        .disabled(model.isApplying)
        .task { await model.loadProviders() }
        .onDisappear { model.reset() }
        .onChange(of: snapshot) { _, _ in model.reset() }
        .onChange(of: model.useLocalModel) { _, _ in model.reset() }
        .onChange(of: model.localModelID) { _, _ in model.reset() }
        .sheet(item: $model.checkpointDeletion, onDismiss: { model.cancelCheckpointDeletion() }) { summary in
            VStack(alignment: .leading, spacing: 12) {
                Text("确认删除本地检查点").font(.title2)
                Text(summary.id.uuidString).textSelection(.enabled)
                Text(summary.root.path).textSelection(.enabled)
                Text("模型：\(summary.provenance.modelID) · 已完成 \(summary.completedCount)/\(summary.paths.count) · 候选 \(summary.candidateBytes) 字节")
                Text("仅删除这条本地续作记录，之后不能从它恢复。不会删除项目源码、事务备份或内存候选。不保证磁盘安全擦除；记录变化会阻断删除。")
                HStack {
                    Button("取消", role: .cancel) { model.cancelCheckpointDeletion() }.disabled(model.isDeletingCheckpoint)
                    Spacer()
                    Button("确认删除此记录", role: .destructive) { Task { await model.confirmCheckpointDeletion(summary) } }
                        .disabled(model.isDeletingCheckpoint)
                }
            }.padding(24).frame(width: 640)
                .interactiveDismissDisabled(model.isDeletingCheckpoint)
        }
        .sheet(item: $model.localConsent) { approval in
            VStack(alignment: .leading, spacing: 12) {
                Text("确认本机源码处理").font(.title2)
                Text("模型：\(approval.model.path)").textSelection(.enabled)
                Text("将执行：\(approval.executable.path)").textSelection(.enabled)
                Text("项目：\(approval.snapshot.root.path)").textSelection(.enabled)
                Text("以下文件全文会通过私有临时文件交给此程序。本应用不调用云端，但所选程序必须可信，离线参数不是网络沙盒。模型/程序文件身份会预检查；不保证对抗恶意本机竞态。生成结果只作候选，不自动应用。")
                if approval.saveCheckpoint {
                    Text("同意将生成代码作为本地明文检查点保存。已恢复候选 \(approval.restoredCandidates.count) 个，本次只处理下列 \(approval.paths.count) 个剩余文件；恢复不继承验证或写入授权。")
                        .font(.caption)
                }
                ProtectionSummary(protection: approval.protection)
                ChunkingSummary(chunking: approval.chunking)
                List(approval.paths, id: \.self) { Text($0) }
                HStack {
                    Button("取消", role: .cancel) { model.reset() }
                    Spacer()
                    Button("确认执行本机候选生成") { model.confirmLocal(approval) }
                }
            }.padding(24).frame(width: 680, height: 480)
        }
        .sheet(item: $model.applicationApproval, onDismiss: { model.discardApplication() }) { approval in
            CandidateApplicationSheet(approval: approval, committing: model.isApplying,
                cancel: { model.discardApplication() },
                confirm: { Task { await model.confirmApplication(approval, acknowledgesRisk: true) } })
        }
        .sheet(item: $model.batchApplicationApproval, onDismiss: { model.discardApplication() }) { approval in
            BatchCandidateApplicationSheet(approval: approval, committing: model.isApplying,
                cancel: { model.discardApplication() },
                confirm: { Task { await model.confirmBatchApplication(approval, acknowledgesRisk: true) } })
        }
        .sheet(item: $model.consent) { approval in
            VStack(alignment: .leading, spacing: 12) {
                Text("确认发送项目源码").font(.title2)
                Text("服务：\(approval.provider.name) · \(approval.provider.kind.rawValue)")
                Text("端点：\(approval.provider.baseURL.absoluteString)").textSelection(.enabled)
                Text("模型：\(approval.provider.modelID)")
                Text("项目：\(approval.snapshot.root.path)").textSelection(.enabled)
                Text("以下文件的完整文本将发送到此端点，可能产生费用。请确认有权发送且不包含凭据；不会自动应用返回结果。")
                if approval.saveCheckpoint {
                    Text("已选择本地检查点：生成代码将以私有权限明文保存，不含密钥或发送授权。恢复候选 \(approval.restoredCandidates.count) 个，本次仅发送下列 \(approval.paths.count) 个剩余文件。")
                        .font(.caption)
                }
                Text("限流、服务暂不可用或连接建立失败且尚无事件时，同一文件最多尝试 3 次。基础等待 1 秒、2 秒，分别增加 0–0.5 秒、0–1 秒随机抖动；有效 Retry-After 为最低等待要求，总等待最多 60 秒，服务要求超过 60 秒则停止。可能重复传输并产生费用。不切换端点或模型，收到任何事件后不自动重试。")
                    .font(.caption).foregroundStyle(.secondary)
                ProtectionSummary(protection: approval.protection)
                ChunkingSummary(chunking: approval.chunking)
                List(approval.paths, id: \.self) { Text($0) }
                HStack {
                    Button("取消", role: .cancel) { model.reset() }
                    Spacer()
                    Button("确认发送并生成候选") { model.confirm(approval) }
                }
            }.padding(24).frame(width: 660, height: 460)
        }
    }

    private func syntaxLabel(_ status: SyntaxValidationStatus) -> String {
        switch status {
        case .passed: "仅语法通过"
        case .failed: "语法失败"
        case .unsupported: "该语言未支持"
        case .unavailable: "编译器不可用"
        case .timedOut: "检查超时"
        }
    }

    private func sourcePane(_ title: String, data: Data) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.headline)
            ScrollView([.horizontal, .vertical]) {
                Text(String(decoding: data, as: UTF8.self))
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ChunkingSummary: View {
    let chunking: RefactorChunking
    static let help = "超过上限的 Swift/Objective-C/Dart 文件仅在词法顶层边界（空行、闭合的大括号块、分号或最外层 #if 结束处）切分并依次发送；每段只看到本段内容，跨段一致性不保证。单个顶层结构超限、其他文件类型，或 Swift 中可能是正则字面量的 `/`（如 a/b、/…/、#/…/#），都会使该文件不发送。按 UTF-8 字节计，不是模型 token。"

    var body: some View {
        if let bytes = chunking.maxChunkBytes {
            Text("分块上限 \(bytes) 字节：超限文件按顶层边界分段发送，整段结果拼接为一个候选；任一段失败则整个文件不保留候选。")
                .font(.caption)
        } else {
            Text("不分块：每个文件整体发送一次。").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ProtectionSummary: View {
    let protection: RefactorProtection

    var body: some View {
        if protection.isEmpty {
            Text("未设置受保护标识符。").font(.caption).foregroundStyle(.secondary)
        } else {
            if !protection.symbols.isEmpty {
                Text("受保护标识符 \(protection.symbols.count) 个：\(protection.symbols.joined(separator: ", "))。仅附加到包含它们的文件；减少出现次数的候选会被拒绝，不代表语义保留。")
                    .font(.caption).textSelection(.enabled)
            }
            if protection.detectsDynamicSurfaces {
                Text("已开启动态/公开接口自动保护：每个 Swift/Objective-C 文件在发送时从自身内容识别名称并附加到其提示词；属于词法启发式，可能遗漏或多保护。")
                    .font(.caption)
            }
        }
    }
}

private struct CandidateApplicationSheet: View {
    let approval: CandidateApplicationApproval
    let committing: Bool
    let cancel: () -> Void
    let confirm: () -> Void
    @State private var acknowledgesRisk = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("确认应用单文件候选").font(.title2)
            Text(approval.root.path).textSelection(.enabled)
            Text(approval.preview.relativePath).font(.headline)
            Text("原文 SHA-256：\(FileDigest.sha256(approval.preview.original))").font(.caption).textSelection(.enabled)
            Text("候选 SHA-256：\(FileDigest.sha256(approval.preview.replacement))").font(.caption).textSelection(.enabled)
            HSplitView {
                code("原文", data: approval.preview.original)
                code("将写入的候选", data: approval.preview.replacement)
            }
            Text("应用会在本机持续保留原文和候选的明文备份，用于恢复与版本切换，不会自动清理。")
                .font(.caption)
            Toggle("我已审阅此文件，知晓仅语法通过，类型、项目构建与行为未验证；接受明文保留并同意写入。", isOn: $acknowledgesRisk)
            HStack {
                Button("取消", role: .cancel, action: cancel).disabled(committing)
                Spacer()
                if committing { ProgressView("正在提交…") }
                Button("确认备份并应用", role: .destructive, action: confirm)
                    .disabled(!acknowledgesRisk || committing)
            }
        }.padding(24).frame(width: 820, height: 560)
        .interactiveDismissDisabled(committing)
    }

    private func code(_ title: String, data: Data) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.headline)
            ScrollView([.horizontal, .vertical]) {
                Text(String(decoding: data, as: UTF8.self)).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
