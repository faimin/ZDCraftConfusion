import SwiftUI
import UniformTypeIdentifiers
import ConfutionCore

@MainActor @Observable final class StegoPanelModel {
    var keyText = "" { didSet { revision = UUID(); output = nil } }
    private(set) var carrier: Data?
    private(set) var payload: Data?
    private(set) var output: Data?
    private(set) var capacity = 0
    private(set) var busy = false
    var status = "仅本机处理；先选择 PNG 和待嵌入文件。"
    var outputIsPNG = false
    private var revision = UUID()

    func generateKey() { guard !busy else { return }; keyText = StegoContainer.generateKey().base64EncodedString() }

    func load(_ url: URL, asCarrier: Bool) async throws {
        guard !busy else { return }
        let current = UUID(); revision = current
        output = nil; busy = true
        defer { busy = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let limit = asCarrier ? PNGCarrier.maxCarrierBytes : StegoContainer.maxPayloadBytes
        let (data, bytes) = try await Task.detached {
            let data = try StegoResourceLoader.readRegularFile(from: url, maxBytes: limit)
            return (data, asCarrier ? try PNGCarrier.capacity(of: data) : 0)
        }.value
        guard revision == current, !Task.isCancelled else { return }
        if asCarrier {
            carrier = data; capacity = bytes
        } else { payload = data }
        revision = UUID(); output = nil
        status = asCarrier ? "PNG 结构和 CRC 已检查；可追加容器 \(capacity) 字节，不代表像素解码已验证。" : "已读取待嵌入文件 \(data.count) 字节。"
    }

    func embed() async { await process(extracting: false) }
    func extract() async { await process(extracting: true) }

    private func process(extracting: Bool) async {
        guard !busy else { return }
        output = nil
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
                if extracting { return try StegoContainer.open(PNGCarrier.extract(from: carrier), key: key) }
                return try PNGCarrier.embed(StegoContainer.seal(payload!, key: key), in: carrier)
            }.value
            guard revision == current, !Task.isCancelled else { return }
            output = result; outputIsPNG = !extracting
            status = extracting ? "认证解密成功，\(result.count) 字节。导出将写入明文，请选择安全位置。" : "已生成 PNG 候选，\(result.count) 字节；原文件未修改。请单独保管密钥。"
        } catch { if revision == current { status = "处理失败：密钥、认证、PNG 结构或容量无效；没有导出结果。" } }
    }

    func clear() {
        revision = UUID(); keyText = ""; carrier = nil; payload = nil; output = nil; capacity = 0
        status = "已清空内存引用；不保证内存安全擦除。"
    }
}

private struct StegoExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data, .png] }
    var bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw StegoError.invalidContainer }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

struct StegoPanelView: View {
    @State private var model = StegoPanelModel()
    @State private var importing = false
    @State private var importCarrier = true
    @State private var exporting = false
    var body: some View {
        Form {
            Section("PNG 认证加密载荷") {
                Text("新应用自有格式：可选 LZFSE 压缩 + AES-256-GCM + PNG 私有附加块，不改变原图像块。不是像素 LSB 隐藏，附加数据可被检测或被优化器删除；不兼容原程序。载体最多 32 MiB，明文最多 8 MiB。提供本地开发加载器 Pod 规格；尚无分片或项目资源事务。")
                HStack {
                    Button("选择 PNG") { importCarrier = true; importing = true }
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
            Text(model.status).textSelection(.enabled)
            if model.busy { ProgressView("正在处理…") }
            Button("清空输入和结果") { model.clear() }.disabled(model.busy || exporting)
        }.formStyle(.grouped)
        .fileImporter(isPresented: $importing, allowedContentTypes: importCarrier ? [.png] : [.data]) { result in
            let carrier = importCarrier
            Task {
                do { try await model.load(result.get(), asCarrier: carrier) }
                catch { model.status = "读取失败；请选择限额内的普通文件及有效 PNG。" }
            }
        }
        .fileExporter(isPresented: $exporting, document: model.output.map { StegoExportDocument(bytes: $0) },
            contentType: model.outputIsPNG ? .png : .data,
            defaultFilename: model.outputIsPNG ? "Confution-carrier.png" : "Confution-extracted.bin") { result in
                switch result {
                case .success: model.status = "已按所选位置导出。项目资源未自动替换。"
                case .failure: model.status = "导出失败；内存结果仍可重试。"
                }
            }
        .onDisappear { model.clear() }
    }
}
