import CryptoKit
import Darwin
import Foundation

struct CompilationRecoveryReport: Sendable {
    var restoredFiles: [String] = []
    var issues: [String] = []
    var hasUnresolvedIssues: Bool { !issues.isEmpty }
}

struct CompilationSourceSnapshot: Sendable {
    let source: URL
    let original: Data
    let candidate: Data
}

/// The index receipt is durable before a source is touched. A missing or corrupt
/// journal therefore remains visible, even if its whole directory disappears.
struct CompilationJournalStore: Sendable {
    let root: URL

    static var defaultRoot: URL {
        defaultRoot(environment: ProcessInfo.processInfo.environment)
    }

    static func defaultRoot(environment: [String: String]) -> URL {
        if let override = environment["CONFUTION_COMPILATION_JOURNAL_ROOT"], override.hasPrefix("/") {
            return URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Confution/CompilationRecovery", isDirectory: true)
    }

    func prepare(snapshots: [CompilationSourceSnapshot]) throws -> CompilationTransaction {
        let snapshots = snapshots.map { CompilationSourceSnapshot(source: $0.source.standardizedFileURL.resolvingSymlinksInPath(),
            original: $0.original, candidate: $0.candidate) }
        try DurableCompilationFile.ensureDirectory(root)
        let lock = try CompilationJournalLock(root: root)
        let pending = try records()
        guard pending.isEmpty else {
            throw APIClientError.other("存在未解决的编译恢复记录，请先恢复或处理冲突：\(root.path)")
        }
        let identifier = UUID().uuidString
        let directory = root.appendingPathComponent(identifier + ".pending", isDirectory: true)
        let entries = try snapshots.map { item in
            CompilationJournal.Entry(path: item.source.path, original: item.original,
                originalDigest: CompilationJournal.digest(item.original),
                candidateDigest: CompilationJournal.digest(item.candidate),
                permissions: try DurableCompilationFile.permissions(item.source))
        }
        guard !entries.isEmpty, Set(entries.map(\.path)).count == entries.count else {
            throw APIClientError.other("编译恢复记录为空或包含重复源文件")
        }
        // A partial prepare is deliberately left visible; no source has yet
        // changed, and recovery will explain an incomplete journal explicitly.
        try DurableCompilationFile.write(Data(identifier.utf8), to: root.appendingPathComponent(identifier + ".index"))
        try DurableCompilationFile.ensureDirectory(directory)
        let journal = CompilationJournal(version: 1, identifier: identifier, entries: entries)
        try DurableCompilationFile.write(JSONEncoder().encode(journal), to: directory.appendingPathComponent("journal.json"))
        return CompilationTransaction(store: self, journal: journal, snapshots: snapshots, lock: lock)
    }

    func recover() -> CompilationRecoveryReport {
        guard FileManager.default.fileExists(atPath: root.path) else { return .init() }
        do {
            let lock = try CompilationJournalLock(root: root)
            defer { withExtendedLifetime(lock) {} }
            var report = CompilationRecoveryReport()
            for identifier in try records() {
                do {
                    let completed = root.appendingPathComponent(identifier + ".completed")
                    if FileManager.default.fileExists(atPath: completed.path) {
                        try finishCleanup(identifier: identifier)
                        continue
                    }
                    let directory = root.appendingPathComponent(identifier + ".pending")
                    let manifest = directory.appendingPathComponent("journal.json")
                    _ = try DurableCompilationFile.permissions(manifest)
                    let journal = try JSONDecoder().decode(CompilationJournal.self, from: Data(contentsOf: manifest))
                    try journal.validate(identifier: identifier)
                    let result = restore(journal)
                    report.restoredFiles += result.restoredFiles
                    report.issues += result.issues
                } catch {
                    report.issues.append("恢复记录丢失、不完整或无法读取（\(identifier)）：\(error.localizedDescription)；保留记录于 \(root.path)")
                }
            }
            return report
        } catch {
            return .init(issues: ["无法检查编译恢复记录：\(error.localizedDescription)；记录目录：\(root.path)"])
        }
    }

    private func records() throws -> [String] {
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        return Set(files.filter { ["index", "pending", "completed"].contains($0.pathExtension) }
            .map { $0.deletingPathExtension().lastPathComponent }).sorted()
    }

    fileprivate func restore(_ journal: CompilationJournal) -> CompilationRecoveryReport {
        var report = CompilationRecoveryReport()
        for entry in journal.entries.reversed() {
            do {
                let source = URL(fileURLWithPath: entry.path)
                _ = try DurableCompilationFile.permissions(source)
                // A parent replaced with a symlink must not redirect recovery.
                guard source.standardizedFileURL.resolvingSymlinksInPath().path == entry.path else {
                    throw APIClientError.other("源文件路径已被符号链接重定向")
                }
                let current = try Data(contentsOf: source)
                let digest = CompilationJournal.digest(current)
                guard digest == entry.candidateDigest || digest == entry.originalDigest else {
                    throw APIClientError.other("文件被其他程序修改，已保留外部修改")
                }
                if digest != entry.originalDigest {
                    try DurableCompilationFile.write(entry.original, to: source, permissions: entry.permissions)
                    report.restoredFiles.append(entry.path)
                }
            } catch {
                report.issues.append("\(entry.path)：\(error.localizedDescription)；原始字节仍在恢复记录 \(root.path)/\(journal.identifier).pending/journal.json")
            }
        }
        if report.issues.isEmpty {
            do { try complete(identifier: journal.identifier) }
            catch { report.issues.append("源码已恢复，但恢复记录清理失败：\(error.localizedDescription)；\(root.path)") }
        }
        return report
    }

    private func complete(identifier: String) throws {
        let pending = root.appendingPathComponent(identifier + ".pending")
        let completed = root.appendingPathComponent(identifier + ".completed")
        guard Darwin.rename(pending.path, completed.path) == 0 else { throw DurableCompilationFile.error("标记恢复完成") }
        try DurableCompilationFile.syncDirectory(root)
        try finishCleanup(identifier: identifier)
    }

    private func finishCleanup(identifier: String) throws {
        let index = root.appendingPathComponent(identifier + ".index")
        if FileManager.default.fileExists(atPath: index.path) { try FileManager.default.removeItem(at: index) }
        try DurableCompilationFile.syncDirectory(root)
        let completed = root.appendingPathComponent(identifier + ".completed")
        if FileManager.default.fileExists(atPath: completed.path) { try FileManager.default.removeItem(at: completed) }
        try DurableCompilationFile.syncDirectory(root)
    }
}

fileprivate struct CompilationJournal: Codable, Sendable {
    struct Entry: Codable, Sendable {
        let path: String
        let original: Data
        let originalDigest: String
        let candidateDigest: String
        let permissions: UInt16
    }
    let version: Int
    let identifier: String
    let entries: [Entry]

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func validate(identifier expected: String) throws {
        guard version == 1, identifier == expected, UUID(uuidString: identifier) != nil,
              !entries.isEmpty, Set(entries.map(\.path)).count == entries.count,
              entries.allSatisfy({ $0.path.hasPrefix("/") && Self.digest($0.original) == $0.originalDigest &&
                  $0.candidateDigest.count == 64 && $0.candidateDigest.allSatisfy({ $0.isHexDigit }) }) else {
            throw APIClientError.other("恢复记录校验失败，未修改任何源文件")
        }
    }
}

/// Immutable ownership keeps the process lock alive across the awaited build.
/// Dropping this object releases only the lock; the journal survives a crash.
final class CompilationTransaction: Sendable {
    private let store: CompilationJournalStore
    private let journal: CompilationJournal
    private let snapshots: [CompilationSourceSnapshot]
    private let lock: CompilationJournalLock

    fileprivate init(store: CompilationJournalStore, journal: CompilationJournal,
                     snapshots: [CompilationSourceSnapshot], lock: CompilationJournalLock) {
        self.store = store
        self.journal = journal
        self.snapshots = snapshots
        self.lock = lock
    }

    func stage() throws {
        for item in snapshots {
            try Task.checkCancellation()
            _ = try DurableCompilationFile.permissions(item.source)
            guard item.source.standardizedFileURL.resolvingSymlinksInPath().path == item.source.path else {
                throw APIClientError.other("暂存前源文件路径已被符号链接重定向：\(item.source.path)")
            }
            guard try Data(contentsOf: item.source) == item.original else {
                throw APIClientError.other("校验开始前源码已改变：\(item.source.path)")
            }
            let mode = try DurableCompilationFile.permissions(item.source)
            try DurableCompilationFile.write(item.candidate, to: item.source, permissions: mode)
        }
    }

    func restore() -> CompilationRecoveryReport {
        defer { withExtendedLifetime(lock) {} }
        return store.restore(journal)
    }
}

// Darwin imports the C struct `flock` under the same Swift name as the
// function. Bind the scalar C signature explicitly to disambiguate it.
@_silgen_name("flock")
private func compilationJournalFlock(_ descriptor: Int32, _ operation: Int32) -> Int32

fileprivate final class CompilationJournalLock: Sendable {
    private let descriptor: Int32
    init(root: URL) throws {
        let path = root.appendingPathComponent(".lock").path
        descriptor = Darwin.open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0o600)
        guard descriptor >= 0 else {
            throw APIClientError.other("另一个编译校验或恢复进程正在使用恢复记录")
        }
    }
    deinit {
        // A fork in another thread can retain this open-file-description until
        // exec closes CLOEXEC descriptors. Closing our fd alone leaves that
        // child's reference holding the lock after its actual owner is gone.
        while compilationJournalFlock(descriptor, LOCK_UN) != 0 && errno == EINTR {}
        Darwin.close(descriptor)
    }
}

fileprivate enum DurableCompilationFile {
    static func error(_ action: String) -> any Error {
        APIClientError.other("\(action)：\(String(cString: strerror(errno)))")
    }

    static func permissions(_ url: URL) throws -> UInt16 {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw error("读取文件属性 \(url.path)") }
        guard info.st_mode & S_IFMT == S_IFREG else {
            throw APIClientError.other("不是普通文件或已变成符号链接：\(url.path)")
        }
        return info.st_mode & 0o777
    }

    static func ensureDirectory(_ directory: URL) throws {
        if FileManager.default.fileExists(atPath: directory.path) { return }
        let parent = directory.deletingLastPathComponent()
        try ensureDirectory(parent)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try syncDirectory(parent)
    }

    static func syncDirectory(_ directory: URL) throws {
        let descriptor = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw error("打开恢复目录") }
        defer { Darwin.close(descriptor) }
        guard fsync(descriptor) == 0 else { throw error("同步恢复目录") }
    }

    /// The temporary file is beside its destination, so rename is atomic. Both
    /// bytes and directory entries are synced before returning to the caller.
    static func write(_ data: Data, to destination: URL, permissions: UInt16 = 0o600) throws {
        let parent = destination.deletingLastPathComponent()
        let temporary = parent.appendingPathComponent(".confution-write-\(UUID().uuidString)")
        let descriptor = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, mode_t(permissions))
        guard descriptor >= 0 else { throw error("创建持久暂存文件") }
        defer {
            Darwin.close(descriptor)
            _ = Darwin.unlink(temporary.path)
        }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let written = Darwin.write(descriptor, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { throw error("写入持久暂存文件") }
                offset += written
            }
        }
        guard fchmod(descriptor, mode_t(permissions)) == 0, fsync(descriptor) == 0 else { throw error("同步持久暂存文件") }
        guard Darwin.rename(temporary.path, destination.path) == 0 else { throw error("原子替换源文件") }
        try syncDirectory(parent)
    }
}
