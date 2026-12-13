import Foundation

/// File work runs on the cooperative pool, never on the view's actor. Each
/// commit checks the source snapshot and creates a verified backup first.
enum SourceFileOperations {
    struct Report: Sendable {
        var changed = 0
        var methods = 0
        var injected = 0
        var preview = ""
        var messages: [String] = []
        var cancelled = false
        var failures = 0

        mutating func append(_ message: String) {
            messages.append(message)
            if messages.count > RecentLogText.maximumEntries { messages.removeFirst() }
        }
    }

    static func checkedURL(_ path: String, root: String) throws -> URL {
        let base = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath()
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard url.path.hasPrefix(base.path + "/"),
              url.resolvingSymlinksInPath().path == url.path,
              !url.pathComponents.contains(".confution-backups") else {
            throw APIClientError.other("拒绝修改项目范围外、符号链接或恢复备份中的文件：\(path)")
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw APIClientError.other("不是普通文件：\(path)")
        }
        return url
    }

    static func replace(_ data: Data, original: Data, url: URL, root: String) throws {
        try Task.checkCancellation()
        _ = try checkedURL(url.path, root: root)
        guard try Data(contentsOf: url) == original else {
            throw APIClientError.other("文件已被其他操作修改，未覆盖：\(url.lastPathComponent)")
        }
        let backup = URL(fileURLWithPath: url.path + ConfutionConstants.backupSuffix)
        var verifiedBackup = backup
        if FileManager.default.fileExists(atPath: backup.path) {
            let attrs = try FileManager.default.attributesOfItem(atPath: backup.path)
            guard attrs[.type] as? FileAttributeType == .typeRegular else {
                throw APIClientError.other("已有不可用的备份，未修改原文件：\(backup.lastPathComponent)")
            }
            if try Data(contentsOf: backup) != original {
                // Preserve the first version used by Code Switch, plus a fresh
                // snapshot for this change (including reverse-map rollback).
                let directory = URL(fileURLWithPath: root).appendingPathComponent(".confution-backups/file-transforms/\(UUID())")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                verifiedBackup = directory.appendingPathComponent("original")
                try original.write(to: verifiedBackup, options: .withoutOverwriting)
                try Data(url.path.utf8).write(to: directory.appendingPathComponent("source-path.txt"), options: .withoutOverwriting)
            }
        } else {
            try original.write(to: backup, options: .withoutOverwriting)
        }
        guard try Data(contentsOf: verifiedBackup) == original else {
            throw APIClientError.other("备份校验失败，未修改原文件")
        }
        try Task.checkCancellation()
        guard try Data(contentsOf: url) == original else { throw APIClientError.other("原文件在备份期间发生变动，未覆盖") }
        try data.write(to: url, options: .atomic)
    }

    static func inject(root: String, rules: [String], settings: CodeInjector.Settings) -> Report {
        var report = Report()
        let files = FileScanner.scanSourceFiles(root: root, blacklistRules: rules).files
            .filter { $0.absolutePath.hasSuffix(".m") || $0.absolutePath.hasSuffix(".mm") }
        for file in files {
            do {
                try Task.checkCancellation()
                let url = try checkedURL(file.absolutePath, root: root)
                let original = try Data(contentsOf: url)
                guard let text = String(data: original, encoding: .utf8) else { throw APIClientError.other("无法读取 UTF-8 源码") }
                let (newText, injected, total) = CodeInjector.inject(into: text, settings: settings, seed: 42)
                report.methods += total
                guard injected > 0 else { continue }
                try replace(Data(newText.utf8), original: original, url: url, root: root)
                report.changed += 1
                report.injected += injected
                report.append("已注入 \(file.relativePath)：\(injected)/\(total) 个方法")
                if report.preview.isEmpty { report.preview = String(newText.prefix(4000)) }
            } catch is CancellationError { report.cancelled = true; break }
            catch { report.failures += 1; report.append("❌ \(file.relativePath)：\(error.localizedDescription)") }
        }
        if Task.isCancelled { report.cancelled = true }
        return report
    }

    static func rename(root: String, rules: [String], mappings: [NameMapping], swift: Bool) -> Report {
        var report = Report()
        let extensions = swift ? [".swift", ".m", ".mm", ".h"] : ConfutionConstants.ocMethodSourceExtensions
        let files = FileScanner.scanFiles(root: root, blacklistRules: rules, extensions: extensions).files.filter { file in
            !swift || file.absolutePath.hasSuffix(".swift") ||
                !file.relativePath.split(separator: "/").contains(where: { ["Pods", "DerivedData", ".build", "build"].contains(String($0)) })
        }
        var sources: [(file: SourceFileRef, data: Data, text: String)] = []
        for file in files {
            do {
                try Task.checkCancellation()
                let url = try checkedURL(file.absolutePath, root: root)
                let data = try Data(contentsOf: url)
                guard let text = String(data: data, encoding: .utf8) else { throw APIClientError.other("无法读取 UTF-8 源码") }
                sources.append((file, data, text))
            } catch is CancellationError { report.cancelled = true; return report }
            catch { report.failures += 1; report.append("❌ \(file.relativePath)：\(error.localizedDescription)") }
        }
        let protected = swift ? Set<String>() : MethodRenameRules.protectedMethods(in: sources.map { ($0.text, $0.file.absolutePath) })
        let safe = mappings.filter { !protected.contains($0.oldName) }
        if safe.count < mappings.count { report.append("已排除 \(mappings.count - safe.count) 个属性或界面绑定方法") }
        let mapping = Dictionary(safe.map { ($0.oldName, $0.newName) }, uniquingKeysWith: { first, _ in first })
        for source in sources {
            do {
                try Task.checkCancellation()
                var text = source.text
                if swift { text = SwiftRenameRules.replaceClassNames(in: text, mapping: mapping) }
                else {
                    for item in safe {
                        text = MethodRenameRules.safeReplace(in: text, original: item.oldName, replacement: item.newName, filePath: source.file.absolutePath)
                    }
                }
                guard text != source.text else { continue }
                try replace(Data(text.utf8), original: source.data, url: URL(fileURLWithPath: source.file.absolutePath), root: root)
                report.changed += 1
            } catch is CancellationError { report.cancelled = true; break }
            catch { report.failures += 1; report.append("❌ \(source.file.relativePath)：\(error.localizedDescription)") }
        }
        if Task.isCancelled { report.cancelled = true }
        return report
    }
}
