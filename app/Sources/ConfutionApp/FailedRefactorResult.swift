import Foundation
import CryptoKit

/// A delivered result rejected by validation. It is never an accepted candidate.
struct FailedRefactorResult: Sendable, Equatable {
    let code: String
    let detail: String
    let backupPath: String?

    /// Original convention: refactored output lives at `<source>.bak` while the
    /// original source is restored. Preserve an existing backup as an extension.
    static func saveBackup(code: String, sourcePath: String, root: String) throws -> String {
        try Task.checkCancellation()
        let source = URL(fileURLWithPath: sourcePath).standardizedFileURL
        let canonicalSource = source.resolvingSymlinksInPath()
        let canonicalRoot = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath()
        guard canonicalSource.path.hasPrefix(canonicalRoot.path + "/"),
              source.lastPathComponent == canonicalSource.lastPathComponent else {
            throw APIClientError.other("失败结果的源文件不在所选项目内，未写入备份")
        }
        let preferred = canonicalSource.appendingPathExtension("bak")
        let target: URL
        // Never replace another tool's backup, a directory or a symbolic link.
        if (try? preferred.resourceValues(forKeys: [.isSymbolicLinkKey])) != nil {
            target = URL(fileURLWithPath: canonicalSource.path + ".failed-\(UUID().uuidString).bak")
        } else {
            target = preferred
        }
        try Data(code.utf8).write(to: target, options: .withoutOverwriting)
        let receipt = Receipt(sourceName: canonicalSource.lastPathComponent,
                              digest: digest(Data(code.utf8)))
        do {
            try JSONEncoder().encode(receipt).write(to: target.appendingPathExtension("confution-failure.json"),
                                                    options: .withoutOverwriting)
        } catch {
            // The generated result still exists; without a receipt it will
            // deliberately be treated as unowned and never auto-deleted.
            throw APIClientError.other("失败结果已保存于 \(target.path)，但清理凭据未保存：\(error.localizedDescription)")
        }
        return target.path
    }

    private struct Receipt: Codable {
        let sourceName: String
        let digest: String
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Called only after accepted code has been written successfully. Receipts
    /// survive restarts; suffixes alone never authorize deleting user files.
    static func removeHistory(sourcePath: String, root: String) throws -> Int {
        let input = URL(fileURLWithPath: sourcePath).standardizedFileURL
        let source = input.resolvingSymlinksInPath()
        let canonicalRoot = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath()
        guard try input.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
              source.path.hasPrefix(canonicalRoot.path + "/") else {
            throw APIClientError.other("失败历史目录已变化，未清理")
        }
        let fm = FileManager.default
        let entries = try fm.contentsOfDirectory(at: source.deletingLastPathComponent(),
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        let receiptSuffix = ".confution-failure.json"
        var removed = 0
        for receiptURL in entries where receiptURL.lastPathComponent.hasSuffix(receiptSuffix) {
            let backupName = String(receiptURL.lastPathComponent.dropLast(receiptSuffix.count))
            let expected = source.lastPathComponent
            guard backupName == expected + ".bak" ||
                    (backupName.hasPrefix(expected + ".failed-") && backupName.hasSuffix(".bak")),
                  try isRegularUnlinked(receiptURL),
                  let receipt = try? JSONDecoder().decode(Receipt.self, from: Data(contentsOf: receiptURL)),
                  receipt.sourceName == expected else { continue }
            let backup = receiptURL.deletingLastPathComponent().appendingPathComponent(backupName)
            guard (try? isRegularUnlinked(backup)) == true,
                  digest(try Data(contentsOf: backup)) == receipt.digest else { continue }
            try fm.removeItem(at: backup)
            try fm.removeItem(at: receiptURL)
            removed += 1
        }
        return removed
    }

    private static func isRegularUnlinked(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        return values.isRegularFile == true && values.isSymbolicLink != true
    }
}
