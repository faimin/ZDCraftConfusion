import Foundation

public protocol ProjectScanning: Sendable {
    func scan(root: URL, options: ScanOptions) async throws -> ProjectSnapshot
}

public enum ScanError: Error, LocalizedError, Sendable {
    case invalidRoot, invalidLimits, fileTooLarge(String), tooManyFiles, cannotEnumerate
    public var errorDescription: String? {
        switch self {
        case .invalidRoot: "请选择有效的项目目录。"
        case .invalidLimits: "扫描限额必须大于零。"
        case .fileTooLarge(let path): "文件超过扫描大小限制：\(path)"
        case .tooManyFiles: "文件数量超过扫描限制。"
        case .cannotEnumerate: "无法读取目录内容。"
        }
    }
}

public actor ProjectScanner: ProjectScanning {
    public init() {}

    public func scan(root: URL, options: ScanOptions = .init()) async throws -> ProjectSnapshot {
        try Task.checkCancellation()
        guard options.maxFiles > 0, options.maxFileBytes > 0 else { throw ScanError.invalidLimits }
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        guard try root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw ScanError.invalidRoot }
        var files: [SourceFileSnapshot] = []
        var skipped: [String] = []
        var directories: [(URL, String)] = [(root, "")]
        let manager = FileManager.default
        var visitedEntries = 0
        while let (directory, relativeDirectory) = directories.popLast() {
            try Task.checkCancellation()
            let children = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey])
            for file in children {
                try Task.checkCancellation()
                visitedEntries += 1
                guard visitedEntries <= 200_000 else { throw ScanError.tooManyFiles }
                let path = relativeDirectory.isEmpty ? file.lastPathComponent : relativeDirectory + "/" + file.lastPathComponent
                let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey])
                if values.isSymbolicLink == true {
                    skipped.append(path)
                } else if values.isDirectory == true {
                    if options.excludedDirectoryNames.contains(file.lastPathComponent) { skipped.append(path) }
                    else { directories.append((file, path)) }
                } else if values.isRegularFile == true, options.extensions.contains(file.pathExtension.lowercased()) {
                    guard files.count < options.maxFiles else { throw ScanError.tooManyFiles }
                    guard (values.fileSize ?? 0) <= options.maxFileBytes else { throw ScanError.fileTooLarge(path) }
                    let handle = try FileHandle(forReadingFrom: file)
                    let data: Data
                    do {
                        data = try handle.read(upToCount: options.maxFileBytes + 1) ?? Data()
                        try handle.close()
                    } catch {
                        try? handle.close()
                        throw error
                    }
                    guard data.count <= options.maxFileBytes else { throw ScanError.fileTooLarge(path) }
                    files.append(.init(relativePath: path, byteCount: data.count, sha256: FileDigest.sha256(data)))
                }
            }
        }
        return ProjectSnapshot(root: root, files: files.sorted { $0.relativePath < $1.relativePath }, skippedPaths: skipped.sorted())
    }
}
