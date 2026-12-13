import AppKit
import Foundation

extension AppState {
    func removeSelectedUnprotectedDirectory() {
        guard let selected = unprotectedSelectedDirectory, unprotectedDirs.contains(selected) else { return }
        unprotectedDirs.removeAll { $0 == selected }
        unprotectedSelectedDirectory = nil
        log("已删除不保护符号目录：" + selected)
    }

    func chooseSwiftExport(mapping: Bool) {
        let path = mapping ? swiftMappingFileText : swiftClassFileText
        let url: URL?
        if path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = mapping ? "swift-mapping.txt" : "swift-classes.txt"
            guard panel.runModal() == .OK else { return }
            url = panel.url
        } else { url = URL(fileURLWithPath: path) }
        guard let url else { return }
        Task {
            if mapping { await exportSwiftMapping(to: url) }
            else { await exportSwiftList(to: url) }
        }
    }

    func exportSwiftList(to url: URL) async {
        guard !swiftClasses.isEmpty else { log("⚠️ 暂无类列表可导出"); return }
        let text = swiftClasses.map(\.name).joined(separator: "\n") + "\n"
        do {
            try await Task.detached { try Data(text.utf8).write(to: url, options: .atomic) }.value
            swiftClassFileText = url.path
            log("✅ 类列表已导出：" + url.path)
        } catch { log("❌ 类列表导出失败：" + error.localizedDescription) }
    }

    func exportSwiftMapping(to url: URL) async {
        guard !swiftMapping.isEmpty else { log("⚠️ 暂无映射可导出"); return }
        let text = swiftMapping.map { "\($0.oldName)=\($0.newName)" }.joined(separator: "\n") + "\n"
        do {
            try await Task.detached { try Data(text.utf8).write(to: url, options: .atomic) }.value
            swiftMappingFileText = url.path
            log("✅ Swift 映射已导出：" + url.path)
        } catch { log("❌ Swift 映射导出失败：" + error.localizedDescription) }
    }

    func importOCMethods(from url: URL) async {
        guard !isRunning else { log("⚠️ 请等待当前任务完成后导入"); return }
        do {
            let names = try await Task.detached {
                let data = try Data(contentsOf: url)
                guard data.count <= 1_048_576, let text = String(data: data, encoding: .utf8) else {
                    throw APIClientError.other("函数列表需为不超过 1 MiB 的 UTF-8 文本")
                }
                var seen = Set<String>(), names: [String] = []
                for (index, line) in text.components(separatedBy: .newlines).enumerated() {
                    let name = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { continue }
                    // The original mapper operates on selector components,
                    // not declarations or colon-delimited selector signatures.
                    guard name.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil else {
                        throw APIClientError.other("第 \(index + 1) 行不是方法名称；每行填写一个方法名，不含冒号或声明")
                    }
                    if seen.insert(name).inserted { names.append(name) }
                }
                guard !names.isEmpty else { throw APIClientError.other("函数列表为空") }
                return names
            }.value
            // Do not replace state while a newly-started mutation is running.
            guard !isRunning else { log("⚠️ 任务已启动，本次导入未应用，请稍后重试"); return }
            ocMethods = names
            ocMapping = []
            ocFuncListText = url.path
            log("✅ 已导入 \(names.count) 个 OC 方法名，旧映射已清除")
        } catch { log("❌ 函数列表导入失败，保留已有结果：" + error.localizedDescription) }
    }
}

enum ApplicationVersion {
    static var display: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        guard let version, !version.isEmpty else { return "开发构建" }
        return build.flatMap { $0.isEmpty || $0 == version ? nil : $0 }.map { "\(version) (\($0))" } ?? version
    }
}
