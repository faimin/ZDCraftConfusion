import Foundation
import CryptoKit
import Darwin

/// CodeSwitchWorker.process_files @0x101978b34, reconstructed from ARM and constants.
enum CodeSwitchService {
    enum Direction: String, CaseIterable, Sendable { case forward, reverse, auto }
    struct Entry: Identifiable, Sendable {
        var id: String { sourcePath }
        let sourcePath: String
        let relativePath: String
        let backupPath: String
        let temporaryPath: String
        let hasBackup: Bool
        let hasTemporary: Bool
        let usesNativeBackup: Bool
        let preservesLegacyHistory: Bool
        let issue: String?
        fileprivate let sourceDigest: String?
        fileprivate let backupDigest: String?
        fileprivate let temporaryDigest: String?
    }
    struct Report: Sendable {
        var changedPaths: [String] = []
        var failures: [String] = []
        var logs: [String] = []
    }

    /// The original worker's eleven patterns. .build is this Swift rebuild's exclusion.
    static let defaultIgnorePatterns = [".git", ".svn", "__pycache__", "*.xcworkspace", "*.xcodeproj",
        "Pods", "build", "DerivedData", ".dart_tool", ".pub", ".pub-cache", ".build", ".confution-backups"]
    private static let switchLock = NSLock()
    private struct SwitchError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func scan(root: String, ignorePatterns: [String] = [], extensions: Set<String> = ["m", "mm", "swift"]) throws -> [Entry] {
        let directory = try checkedRoot(root)
        let physicalDirectory = try physicalURL(directory)
        let fm = FileManager.default
        let patterns = defaultIgnorePatterns + ignorePatterns
        var enumerationError: Error?
        guard let enumerator = fm.enumerator(at: physicalDirectory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            errorHandler: { _, error in enumerationError = error; return true }) else {
            throw SwitchError(message: "无法读取代码切换目录")
        }
        var entries: [Entry] = []
        for case let physicalFile as URL in enumerator {
            try Task.checkCancellation()
            let relative = relativePath(physicalFile, root: physicalDirectory)
            if shouldIgnore(relative, patterns: patterns) { enumerator.skipDescendants(); continue }
            let values = try physicalFile.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            if values.isDirectory == true { continue }
            // Foundation may enumerate /var as /private/var. Preserve the selected root's
            // spelling for caller selection while comparing physical paths for containment.
            let file = directory.appendingPathComponent(relative)
            guard extensions.contains(file.pathExtension) else { continue }
            let legacyBackup = file.path + ".bak"
            let legacyTemporary = file.path + ".tmp"
            let nativeBackup = file.path + ".confution-bak"
            let nativeTemporary = file.path + ".confution-tmp"
            let legacyExists = exists(legacyBackup) || exists(legacyTemporary)
            let nativeExists = exists(nativeBackup) || exists(nativeTemporary)
            guard legacyExists || nativeExists else { continue }
            // Applying a successful retry saves the original in the native
            // chain while retaining the rejected output in .bak. Only rotate
            // the applied version's chain; the legacy files remain history.
            let backup = nativeExists ? nativeBackup : legacyBackup
            let temporary = nativeExists ? nativeTemporary : legacyTemporary
            let hasBackup = exists(backup), hasTemporary = exists(temporary)
            var issue: String?
            if hasBackup && hasTemporary { issue = "备份和临时版本同时存在，保留全部版本并暂停切换" }
            var sourceDigest: String?, backupDigest: String?, temporaryDigest: String?
            do {
                sourceDigest = try digest(file.path, root: directory)
                if hasBackup { backupDigest = try digest(backup, root: directory) }
                if hasTemporary { temporaryDigest = try digest(temporary, root: directory) }
            } catch { issue = error.localizedDescription }
            entries.append(.init(sourcePath: file.path, relativePath: relative, backupPath: backup,
                temporaryPath: temporary, hasBackup: hasBackup, hasTemporary: hasTemporary,
                usesNativeBackup: nativeExists, preservesLegacyHistory: nativeExists && legacyExists, issue: issue,
                sourceDigest: sourceDigest, backupDigest: backupDigest, temporaryDigest: temporaryDigest))
        }
        if let enumerationError { throw SwitchError(message: "部分目录无法读取：\(enumerationError.localizedDescription)") }
        return entries.sorted { $0.relativePath < $1.relativePath }
    }

    static func perform(root: String, entries: [Entry], selectedPaths: Set<String>, direction: Direction) -> Report {
        switchLock.lock()
        defer { switchLock.unlock() }
        var report = Report()
        do {
            let directory = try checkedRoot(root)
            guard !selectedPaths.isEmpty else { throw SwitchError(message: "请先勾选要切换的文件") }
            let knownPaths = Set(entries.map(\.sourcePath))
            for path in selectedPaths.subtracting(knownPaths).sorted() {
                report.failures.append("\((path as NSString).lastPathComponent)：不在当前扫描列表中，请刷新")
            }
            for entry in entries where selectedPaths.contains(entry.sourcePath) {
                if Task.isCancelled { report.logs.append("代码切换已停止，尚未处理的文件保持原状"); break }
                do {
                    if let issue = entry.issue { throw SwitchError(message: issue) }
                    try checkSnapshot(entry, root: directory)
                    let forward: Bool
                    switch direction {
                    case .forward: forward = true
                    case .reverse: forward = false
                    case .auto:
                        guard entry.hasBackup != entry.hasTemporary else {
                            throw SwitchError(message: "无法判断切换方向，请检查备份与临时版本")
                        }
                        forward = entry.hasBackup
                    }
                    let alternative = forward ? entry.backupPath : entry.temporaryPath
                    let savedCurrent = forward ? entry.temporaryPath : entry.backupPath
                    guard exists(alternative) else {
                        throw SwitchError(message: forward ? "没有备份版本可切换" : "没有临时版本可恢复")
                    }
                    guard !exists(savedCurrent) else {
                        throw SwitchError(message: "目标替代版本已存在，未覆盖任何文件")
                    }
                    let source = URL(fileURLWithPath: entry.sourcePath)
                    let saved = URL(fileURLWithPath: savedCurrent)
                    let replacement = URL(fileURLWithPath: alternative)
                    let fm = FileManager.default
                    try fm.moveItem(at: source, to: saved)
                    do { try fm.moveItem(at: replacement, to: source) }
                    catch {
                        do { try fm.moveItem(at: saved, to: source) }
                        catch { throw SwitchError(message: "替换失败，恢复也未成功；当前版本保留在 \(savedCurrent)，请检查后重试") }
                        throw SwitchError(message: "替换失败，已恢复当前源码：\(error.localizedDescription)")
                    }
                    report.changedPaths.append(entry.sourcePath)
                    report.logs.append("\(entry.relativePath)：\(forward ? "已切换到备份版本" : "已恢复临时保存的版本")")
                    if entry.preservesLegacyHistory {
                        report.logs.append("\(entry.relativePath)：使用已应用结果的备份，旧版备份与失败历史保持原状")
                    }
                } catch { report.failures.append("\(entry.relativePath)：\(error.localizedDescription)") }
            }
        } catch { report.failures.append(error.localizedDescription) }
        report.logs.append("代码切换完成：成功 \(report.changedPaths.count) 个，未切换 \(report.failures.count) 个")
        return report
    }

    private static func checkedRoot(_ path: String) throws -> URL {
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SwitchError(message: "请先选择源码目录")
        }
        let root = URL(fileURLWithPath: path).standardizedFileURL
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &directory), directory.boolValue else {
            throw SwitchError(message: "代码切换目录不存在或不是文件夹")
        }
        try rejectRecoveryPath(root)
        try rejectRecoveryPath(physicalURL(root))
        return root
    }

    private static func rejectRecoveryPath(_ url: URL) throws {
        guard !url.pathComponents.contains(".confution-backups") else {
            throw SwitchError(message: "恢复备份目录不可用于代码切换")
        }
    }

    private static func shouldIgnore(_ relative: String, patterns: [String]) -> Bool {
        let components = relative.split(separator: "/").map(String.init)
        return patterns.contains { pattern in
            let normalized = pattern.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return fnmatch(normalized, relative, 0) == 0 || components.contains { fnmatch(normalized, $0, 0) == 0 }
        }
    }

    private static func relativePath(_ url: URL, root: URL) -> String {
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        return String(url.path.dropFirst(prefix.count))
    }

    private static func exists(_ path: String) -> Bool {
        // attributesOfItem sees dangling symbolic links too; they must never become destinations.
        (try? FileManager.default.attributesOfItem(atPath: path)) != nil
    }

    private static func digest(_ path: String, root: URL) throws -> String {
        let file = URL(fileURLWithPath: path).standardizedFileURL
        try rejectRecoveryPath(file)
        try rejectRecoveryPath(physicalURL(file))
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let physicalRoot = try physicalURL(root)
        let physicalPrefix = physicalRoot.path.hasSuffix("/") ? physicalRoot.path : physicalRoot.path + "/"
        guard file.path.hasPrefix(prefix), try physicalURL(file).path.hasPrefix(physicalPrefix) else {
            throw SwitchError(message: "文件越过了代码切换目录")
        }
        var component = file
        while component.path != root.path {
            let attributes = try FileManager.default.attributesOfItem(atPath: component.path)
            if attributes[.type] as? FileAttributeType == .typeSymbolicLink {
                throw SwitchError(message: "文件或目录为符号链接，未修改源码")
            }
            component.deleteLastPathComponent()
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw SwitchError(message: "替代版本不是普通文件")
        }
        return SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
    }

    private static func physicalURL(_ url: URL) throws -> URL {
        guard let physical = realpath(url.path, nil) else {
            throw SwitchError(message: "无法确认文件位置：\(url.lastPathComponent)")
        }
        defer { free(physical) }
        return URL(fileURLWithPath: String(cString: physical))
    }

    private static func checkSnapshot(_ entry: Entry, root: URL) throws {
        let legacy = entry.backupPath == entry.sourcePath + ".bak" && entry.temporaryPath == entry.sourcePath + ".tmp"
        let native = entry.backupPath == entry.sourcePath + ".confution-bak" && entry.temporaryPath == entry.sourcePath + ".confution-tmp"
        guard legacy || native else { throw SwitchError(message: "替代文件路径无效，请重新扫描") }
        guard entry.sourceDigest == (try digest(entry.sourcePath, root: root)),
              entry.hasBackup == exists(entry.backupPath), entry.hasTemporary == exists(entry.temporaryPath) else {
            throw SwitchError(message: "扫描后版本已变化，请刷新列表后再切换")
        }
        if legacy {
            // A newly applied native version supersedes the scanned legacy
            // choice. Require a new scan instead of switching stale history.
            guard !exists(entry.sourcePath + ".confution-bak"), !exists(entry.sourcePath + ".confution-tmp") else {
                throw SwitchError(message: "扫描后发现新的应用备份，请刷新列表后再切换")
            }
        }
        if entry.hasBackup, entry.backupDigest != (try digest(entry.backupPath, root: root)) {
            throw SwitchError(message: "扫描后备份已变化，请刷新列表后再切换")
        }
        if entry.hasTemporary, entry.temporaryDigest != (try digest(entry.temporaryPath, root: root)) {
            throw SwitchError(message: "扫描后临时版本已变化，请刷新列表后再切换")
        }
    }
}
