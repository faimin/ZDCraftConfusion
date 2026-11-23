import SwiftUI
import UniformTypeIdentifiers
import ConfutionCore

private struct LogExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        bytes = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

struct WorkbenchLogView: View {
    @Bindable var model: WorkbenchModel
    @State private var exportDocument: LogExportDocument?
    @State private var reviewing = false
    @State private var exporting = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("级别", selection: $model.logLevel) {
                    Text("全部").tag(Optional<WorkbenchLogLevel>.none)
                    ForEach(WorkbenchLogLevel.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }.frame(width: 140)
                TextField("筛选固定事件（最多 512 字节）", text: $model.logQuery)
                Button("审阅并导出…") {
                    do { exportDocument = .init(bytes: try model.exportFilteredLogs()); reviewing = true }
                    catch { model.errorMessage = "日志导出准备失败。" }
                }
                Button("清空内存日志") { model.logs.clear() }
            }
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach(model.filteredLogs) { entry in
                        Text("\(entry.timestamp.formatted(date: .omitted, time: .standard)) [\(entry.level.rawValue)] \(entry.message)")
                            .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 100)
        }
        .sheet(isPresented: $reviewing) {
            VStack(alignment: .leading, spacing: 12) {
                Text("审阅日志导出快照").font(.title2)
                Text("仅工作台扫描／恢复固定事件，含时间和事件 UUID；不包含其他模块完整诊断。系统保存面板确认后才写盘；请选择新文件名避免覆盖。")
                ScrollView { Text(String(decoding: exportDocument?.bytes ?? Data(), as: UTF8.self)).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                HStack {
                    Button("取消", role: .cancel) { reviewing = false; exportDocument = nil }
                    Spacer()
                    Button("保存已审阅快照…") { reviewing = false; exporting = true }
                }
            }.padding(24).frame(width: 680, height: 420)
        }
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .json, defaultFilename: "Confution-events.json") { result in
            if case .failure = result { model.errorMessage = "日志保存失败。" }
            exportDocument = nil
        }
    }
}
