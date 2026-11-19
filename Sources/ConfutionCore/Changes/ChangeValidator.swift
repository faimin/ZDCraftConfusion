import Foundation

public enum ChangeError: Error, LocalizedError, Sendable {
    case invalidPath(String), conflict(String), invalidJournal, duplicatePath(String), invalidBackup(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPath(let path): "路径无效或包含符号链接：\(path)"
        case .conflict(let path): "文件已被修改，操作已停止：\(path)"
        case .invalidJournal: "恢复记录无效，未覆盖任何未知内容。"
        case .duplicatePath(let path): "存在重复或大小写冲突路径：\(path)"
        case .invalidBackup(let path): "备份内容校验失败：\(path)"
        }
    }
}

enum ChangeValidator {
    static func file(root: URL, relativePath: String) throws -> URL {
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }), !relativePath.contains("\0") else {
            throw ChangeError.invalidPath(relativePath)
        }
        var current = root.standardizedFileURL.resolvingSymlinksInPath()
        for part in parts {
            current.appendPathComponent(String(part))
            guard try current.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                throw ChangeError.invalidPath(relativePath)
            }
        }
        guard try current.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw ChangeError.invalidPath(relativePath)
        }
        return current
    }
}
