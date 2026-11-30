import SwiftUI
import UniformTypeIdentifiers
import ConfutionCore

@MainActor @Observable final class StegoPanelModel {
    var keyText = "" { didSet { revision = UUID(); output = nil; shardOutputs = []; applicationApproval = nil } }
    private(set) var applicationApproval: StegoApplicationApproval?
    private(set) var lastTransaction: UUID?
    private let application: StegoApplication
    private var approvedRevision: UUID?
    private(set) var carriers: [Data] = []
    private(set) var shardOutputs: [Data] = []
    private(set) var selectedShard = 0
    private(set) var carrier: Data?
    private(set) var payload: Data?
    private(set) var output: Data?
    private(set) var capacity = 0
    private(set) var busy = false
    var status = "仅本机处理；先选择 PNG/JPEG 载体和待嵌入文件。"
    /// True when the output is a carrier image (PNG or JPEG), not extracted plaintext.
    var outputIsPNG = false
    var outputIsJPEG: Bool { output.map { StegoCarrier.format(of: $0) == .jpeg } ?? false }
    var outputExtension: String { outputIsJPEG ? "jpg" : "png" }
    private var revision = UUID()

    init(changeStore: ChangeStore = ChangeStore(storageDirectory: URL.applicationSupportDirectory.appending(path: "ConfutionNative/transactions"))) {
        application = StegoApplication(store: changeStore)
    }

    func prepareApplication(root: URL, paths: [String]) async {
        guard !busy else { return }
        applicationApproval = nil
        let outputs = shardOutputs.isEmpty ? (outputIsPNG ? output.map { [$0] } ?? [] : []) : shardOutputs
        let originals = shardOutputs.isEmpty ? carrier.map { [$0] } ?? [] : carriers
        guard !outputs.isEmpty, paths.count == outputs.count, originals.count == outputs.count else {
            status = "每个生成载体必须对应一个项目内同格式（.png 或 .jpg/.jpeg）的现有资源相对路径；明文不能应用。"; return
        }
        let current = revision
        busy = true
        defer { busy = false }
        let access = root.startAccessingSecurityScopedResource()
        defer { if access { root.stopAccessingSecurityScopedResource() } }
        do {
            let replacements = paths.indices.map { FileReplacement(relativePath: paths[$0],
                expectedOriginalSHA256: FileDigest.sha256(originals[$0]), replacement: outputs[$0]) }
            let approval = try await application.prepare(root: root, replacements: replacements)
            guard revision == current, !Task.isCancelled else { await application.discard(id: approval.id); return }
            approvedRevision = current; applicationApproval = approval
        } catch { status = "无法准备资源应用：路径、扩展名与格式不符、原文件快照或载体候选无效。" }
    }

    func discardApplication() {
        let id = applicationApproval?.id
        applicationApproval = nil; approvedRevision = nil
        if let id { Task { await application.discard(id: id) } }
    }

    func confirmApplication(_ approval: StegoApplicationApproval) async {
        guard !busy, applicationApproval?.id == approval.id, approvedRevision == revision else { return }
        applicationApproval = nil; approvedRevision = nil; busy = true
        defer { busy = false }
        let access = approval.root.startAccessingSecurityScopedResource()
        defer { if access { approval.root.stopAccessingSecurityScopedResource() } }
        do {
            lastTransaction = try await application.confirm(id: approval.id)
            output = nil; shardOutputs = []
            status = "载体资源已应用并备份；可在任务与恢复中按事务恢复。未验证工程构建。"
        } catch { status = "应用中止：冲突或写入失败。请到任务与恢复检查可能的部分事务，不会强制覆盖。" }
    }

    func generateKey() { guard !busy else { return }; keyText = StegoContainer.generateKey().base64EncodedString() }

    func loadCarriers(_ urls: [URL]) async throws {
        guard !busy else { return }
        discardApplication()
        revision = UUID(); output = nil; shardOutputs = []; carriers = []
        guard (2...StegoShard.maxShards).contains(urls.count) else { throw StegoError.sizeLimit }
        let current = UUID(); revision = current
        output = nil; shardOutputs = []; busy = true
        defer { busy = false }
        let access = urls.map { $0.startAccessingSecurityScopedResource() }
        defer { for (url, started) in zip(urls, access) where started { url.stopAccessingSecurityScopedResource() } }
        let loaded = try await Task.detached {
            var result: [Data] = []
            var total = 0
            for url in urls {
                let data = try StegoResourceLoader.readRegularFile(from: url, maxBytes: PNGCarrier.maxCarrierBytes)
                total += data.count
                guard total <= StegoShard.maxAggregateCarrierBytes else { throw StegoError.sizeLimit }
                _ = try StegoCarrier.capacity(of: data)
                result.append(data)
            }
            return result
        }.value
        guard revision == current, !Task.isCancelled else { return }
        carriers = loaded
        status = "已读取 \(loaded.count) 个分片载体；输入总量最多 64 MiB。嵌入时会拒绝已有载荷。"
    }

    func embedShards() async { await processShards(extracting: false) }
    func extractShards() async { await processShards(extracting: true) }

    func selectShard(_ index: Int) {
        guard !busy, shardOutputs.indices.contains(index) else { return }
        selectedShard = index; output = shardOutputs[index]; outputIsPNG = true
    }

    private func processShards(extracting: Bool) async {
        guard !busy else { return }
        discardApplication()
        output = nil; shardOutputs = []
        guard (2...StegoShard.maxShards).contains(carriers.count),
              let key = Data(base64Encoded: keyText), key.count == 32,
              extracting || payload != nil else { status = "请选择 2–32 个 PNG/JPEG 载体和有效密钥；嵌入还需要明文文件。"; return }
        let current = UUID(); revision = current
        let carriers = carriers, payload = payload
        busy = true
        defer { busy = false }
        do {
            let result = try await Task.detached { () throws -> [Data] in
                if extracting {
                    var frames: [Data] = []
                    var bytes = 0
                    for carrier in carriers {
                        let frame = try StegoCarrier.extract(from: carrier)
                        bytes += frame.count
                        guard bytes <= PNGCarrier.maxContainerBytes + StegoShard.maxShards * 73 else { throw StegoError.sizeLimit }
                        frames.append(frame)
                    }
                    return [try StegoContainer.open(StegoShard.join(frames), key: key)]
                }
                return try StegoShard.embed(payload!, key: key, carriers: carriers)
            }.value
            guard revision == current, !Task.isCancelled else { return }
            outputIsPNG = !extracting
            if extracting { output = result[0] }
            else { shardOutputs = result; selectedShard = 0; output = result[0] }
            status = extracting ? "分片完整且认证成功；导出结果是明文。" : "已生成 \(result.count) 个载体分片；请逐一导出并保存全部分片，缺一不可。"
        } catch { if revision == current { status = "分片处理失败：缺片、重复、混组、容量或认证错误；没有结果。" } }
    }

    func load(_ url: URL, asCarrier: Bool) async throws {
        guard !busy else { return }
        discardApplication()
        let current = UUID(); revision = current
        output = nil; shardOutputs = []; busy = true
        defer { busy = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let limit = asCarrier ? PNGCarrier.maxCarrierBytes : StegoContainer.maxPayloadBytes
        let (data, bytes) = try await Task.detached {
            let data = try StegoResourceLoader.readRegularFile(from: url, maxBytes: limit)
            return (data, asCarrier ? try StegoCarrier.capacity(of: data) : 0)
        }.value
        guard revision == current, !Task.isCancelled else { return }
        if asCarrier {
            carrier = data; capacity = bytes
        } else { payload = data }
        revision = UUID(); output = nil; shardOutputs = []
        status = asCarrier ? "载体结构已检查（PNG 块/CRC 或 JPEG 段结构）；可追加容器 \(capacity) 字节，不代表图像解码已验证。" : "已读取待嵌入文件 \(data.count) 字节。"
    }

    func embed() async { await process(extracting: false) }
    func extract() async { await process(extracting: true) }

    private func process(extracting: Bool) async {
        guard !busy else { return }
        discardApplication()
        output = nil; shardOutputs = []
        guard let carrier, let key = Data(base64Encoded: keyText), key.count == 32,
              extracting || payload != nil else { status = "请选择有效输入并提供 Base64 编码的 32 字节密钥。"; return }
        let payload = payload
        let current = UUID(); revision = current
        busy = true
        defer { busy = false }
        do {
            // Data-only work on a non-main executor; no project URLs or keys
            // stored outside this operation and the explicitly visible field.
            let result = try await Task.detached {
                if extracting { return try StegoContainer.open(StegoCarrier.extract(from: carrier), key: key) }
                return try StegoCarrier.embed(StegoContainer.seal(payload!, key: key), in: carrier)
            }.value
            guard revision == current, !Task.isCancelled else { return }
            output = result; outputIsPNG = !extracting
            status = extracting ? "认证解密成功，\(result.count) 字节。导出将写入明文，请选择安全位置。" : "已生成载体候选，\(result.count) 字节；原文件未修改。请单独保管密钥。"
        } catch { if revision == current { status = "处理失败：密钥、认证、载体结构或容量无效；没有导出结果。" } }
    }

    func clear() {
        discardApplication()
        revision = UUID(); keyText = ""; carrier = nil; payload = nil; output = nil; capacity = 0; carriers = []; shardOutputs = []
        status = "已清空内存引用；不保证内存安全擦除。"
    }
}

private struct StegoExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data, .png, .jpeg] }
    var bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw StegoError.invalidContainer }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

struct StegoPanelView: View {
    var projectRoot: URL?
    @State private var model = StegoPanelModel()
    @State private var resourcePaths = ""
    @State private var importing = false
    @State private var importCarrier = true
    @State private var exporting = false
    @State private var importingShards = false
    var body: some View {
        Form {
            Section("PNG/JPEG 认证加密载荷") {
                Text("新应用自有格式：可选 LZFSE 压缩 + AES-256-GCM，写入 PNG 私有附加块或 JPEG APP11 应用段（插在 JFIF/Exif 段之后），不改变原图像数据。不是像素/DCT 系数隐藏，附加数据可被检测，也可能被优化器、元数据清理或重新编码删除；不兼容原程序。载体最多 32 MiB，明文最多 8 MiB。分片可混用 PNG 与 JPEG。提供本地开发加载器 Pod 规格；资源应用需单独审阅确认。")
                HStack {
                    Button("选择 PNG/JPEG 载体") { importCarrier = true; importing = true }
                    Button("选择待嵌入文件") { importCarrier = false; importing = true }
                }
                Text("载体 \(model.carrier?.count ?? 0) 字节 · 明文 \(model.payload?.count ?? 0) 字节 · 可追加 \(model.capacity) 字节")
                SecureField("Base64 32 字节密钥", text: $model.keyText)
                Button("生成新随机密钥（请立即复制保管）") { model.generateKey() }
                TextField("密钥（显式可复制；不会保存或记录）", text: $model.keyText)
                HStack {
                    Button("加密并嵌入候选") { Task { await model.embed() } }
                    Button("提取并认证解密") { Task { await model.extract() } }
                    Button("导出结果…") { exporting = true }.disabled(model.output == nil)
                }
                Text("导出可能覆盖你在保存面板中选择的文件；请使用新路径保留原载体。解密结果是明文，导出前确认保存位置。密钥丢失无法恢复；此处不会自动保存密钥。")
                    .font(.caption).foregroundStyle(.secondary)
            }.disabled(model.busy || exporting)
            if let root = projectRoot {
                Section("应用到已选项目的现有资源") {
                    Text(root.path).textSelection(.enabled)
                    Text("每行填写一个与载体同格式的资源相对路径（.png 或 .jpg/.jpeg），顺序对应导入载体顺序。仅替换内容哈希与导入原载体一致的现有文件；不新增、不移动、不写入解密明文。")
                        .font(.caption)
                    TextEditor(text: $resourcePaths).frame(height: 70).accessibilityLabel("项目资源相对路径，每行一个")
                    Button("审阅资源应用…") {
                        let paths = resourcePaths.components(separatedBy: .newlines).filter { !$0.isEmpty }
                        Task { await model.prepareApplication(root: root, paths: paths) }
                    }
                    if let id = model.lastTransaction { Text("最近资源事务：\(id)").textSelection(.enabled) }
                }.disabled(model.busy || exporting)
            }
            Section("多载体分片") {
                Button("选择 2–32 个 PNG/JPEG 载体") { importingShards = true }
                Text("已选 \(model.carriers.count) 个 · 总输入/输出分别最多 64 MiB。分片头可见；只在重组完整且通过 AES-GCM 认证后返回明文，输入顺序不限。")
                    .font(.caption)
                HStack {
                    Button("加密分片并嵌入") { Task { await model.embedShards() } }
                    Button("重组并认证解密") { Task { await model.extractShards() } }
                }
                if !model.shardOutputs.isEmpty {
                    Picker("选择待导出分片", selection: Binding(get: { model.selectedShard }, set: { model.selectShard($0) })) {
                        ForEach(0..<model.shardOutputs.count, id: \.self) { index in Text("分片 \(index + 1)").tag(index) }
                    }
                    Text("使用上方导出按钮逐一保存全部分片；文件名须不同，未保存分片会导致无法恢复。")
                        .font(.caption)
                }
            }.disabled(model.busy || exporting)
            Text(model.status).textSelection(.enabled)
            if model.busy { ProgressView("正在处理…") }
            Button("清空输入和结果") { model.clear() }.disabled(model.busy || exporting)
        }.formStyle(.grouped)
        .fileImporter(isPresented: $importing, allowedContentTypes: importCarrier ? [.png, .jpeg] : [.data]) { result in
            let carrier = importCarrier
            Task {
                do { try await model.load(result.get(), asCarrier: carrier) }
                catch { model.status = "读取失败；请选择限额内的普通文件及有效 PNG/JPEG。" }
            }
        }
        .fileImporter(isPresented: $importingShards, allowedContentTypes: [.png, .jpeg], allowsMultipleSelection: true) { result in
            Task {
                do { try await model.loadCarriers(result.get()) }
                catch { model.status = "多载体读取失败：请选择 2–32 个限额内的普通 PNG/JPEG 文件。" }
            }
        }
        .fileExporter(isPresented: $exporting, document: model.output.map { StegoExportDocument(bytes: $0) },
            contentType: model.outputIsPNG ? (model.outputIsJPEG ? .jpeg : .png) : .data,
            defaultFilename: model.outputIsPNG ? (model.shardOutputs.isEmpty ? "Confution-carrier.\(model.outputExtension)" : "Confution-part-\(model.selectedShard + 1).\(model.outputExtension)") : "Confution-extracted.bin") { result in
                switch result {
                case .success: model.status = "已按所选位置导出。项目资源未自动替换。"
                case .failure: model.status = "导出失败；内存结果仍可重试。"
                }
            }
        .onDisappear { model.clear() }
        .onChange(of: projectRoot) { _, _ in model.clear() }
        .sheet(item: Binding(get: { model.applicationApproval }, set: { if $0 == nil { model.discardApplication() } })) { approval in
            VStack(alignment: .leading, spacing: 12) {
                Text("确认替换载体资源").font(.title2)
                Text(approval.root.path).textSelection(.enabled)
                Text("将备份并替换以下全部现有文件。多文件不是文件系统级原子事务；中途失败可能部分应用，请使用任务与恢复。图片附加块可能被构建工具删除；工程构建和运行行为未验证。密钥不会保存到备份或日志。")
                Text("本机将持续保留原资源和候选资源的逐字节备份，不会自动清理；备份本身没有额外加密保护。")
                    .font(.caption)
                List(approval.previews) { preview in
                    VStack(alignment: .leading) {
                        Text(preview.relativePath)
                        Text("\(preview.original.count) → \(preview.replacement.count) 字节").font(.caption)
                        Text("候选 SHA-256：\(FileDigest.sha256(preview.replacement))").font(.caption).textSelection(.enabled)
                    }
                }
                HStack {
                    Button("取消", role: .cancel) { model.discardApplication() }
                    Spacer()
                    Button("确认备份并替换全部资源", role: .destructive) { Task { await model.confirmApplication(approval) } }
                }
            }.padding(24).frame(width: 680, height: 460)
        }
    }
}
