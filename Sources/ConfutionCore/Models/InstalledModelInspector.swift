import Foundation
import Darwin

public enum InstalledModelFormat: String, Sendable { case gguf, safetensorsDirectory }
public enum InstalledModelError: Error, Sendable { case unsupported, invalidMetadata, limitExceeded, unreadable }

public struct InstalledModel: Sendable {
    public let location: URL
    public let format: InstalledModelFormat
    public let byteCount: Int64
    public let ggufVersion: UInt32?
    public let architecture: String?
    public let weightFiles: [URL]
    public let missingAssets: [String]
    public let warnings: [String]
    public var isGenerationVerified: Bool { false }
}

/// Inventory only. Never loads tensors, executes model code, contacts a service,
/// or infers runtime compatibility from a filename or quantization metadata.
public actor InstalledModelInspector {
    public init() {}

    public func inspect(_ location: URL) throws -> InstalledModel {
        try Task.checkCancellation()
        let url = location.standardizedFileURL.resolvingSymlinksInPath()
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey])
        if values.isDirectory == true { return try inspectDirectory(url) }
        guard values.isRegularFile == true, location.pathExtension.lowercased() == "gguf" else { throw InstalledModelError.unsupported }
        let header = try read(url, count: 24)
        guard header.count == 24, Array(header.prefix(4)) == [71, 71, 85, 70] else { throw InstalledModelError.invalidMetadata }
        let version = header[4..<8].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << ($1.offset * 8) }
        guard [2, 3].contains(version) else { throw InstalledModelError.unsupported }
        return InstalledModel(location: url, format: .gguf, byteCount: Int64(values.fileSize ?? 0), ggufVersion: version,
            architecture: nil, weightFiles: [url], missingAssets: [],
            warnings: ["仅识别 GGUF 文件头；张量、架构、分词器与分片完整性及运行时加载尚未验证。"])
    }

    private func inspectDirectory(_ root: URL) throws -> InstalledModel {
        // Directory enumeration, rather than contentsOfDirectory, bounds allocation.
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles]) else { throw InstalledModelError.unreadable }
        var files: [String: URL] = [:]
        var count = 0
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            count += 1
            guard count <= 10_000 else { throw InstalledModelError.limitExceeded }
            files[url.lastPathComponent] = url
        }
        guard let configURL = files["config.json"] else { throw InstalledModelError.invalidMetadata }
        let config = try json(configURL)
        guard let architecture = config["model_type"] as? String, !architecture.isEmpty, architecture.utf8.count <= 256 else {
            throw InstalledModelError.invalidMetadata
        }
        var missing: [String] = []
        let names: [String]
        if let index = files["model.safetensors.index.json"] {
            let object = try json(index)
            guard let map = object["weight_map"] as? [String: String], !map.isEmpty, map.count <= 100_000 else {
                throw InstalledModelError.invalidMetadata
            }
            names = Set(map.values).sorted()
            guard names.allSatisfy({ !$0.isEmpty && !$0.contains("/") && !$0.contains("\\") && !$0.contains("\0") && $0.hasSuffix(".safetensors") }) else {
                throw InstalledModelError.invalidMetadata
            }
        } else {
            names = files.keys.filter { $0.hasSuffix(".safetensors") }.sorted()
        }
        if names.isEmpty { missing.append("*.safetensors") }
        var weights: [URL] = []
        var total: Int64 = 0
        for name in names {
            try Task.checkCancellation()
            guard let url = files[name] else { missing.append(name); continue }
            let values = try regular(url)
            let bytes = Int64(values.fileSize ?? 0)
            guard bytes > 0, total <= Int64.max - bytes else { throw InstalledModelError.invalidMetadata }
            total += bytes
            weights.append(url)
        }
        if let tokenizer = files["tokenizer.json"] ?? files["tokenizer.model"] { _ = try regular(tokenizer) }
        else { missing.append("tokenizer.json / tokenizer.model") }
        return InstalledModel(location: root, format: .safetensorsDirectory, byteCount: total, ggufVersion: nil,
            architecture: architecture, weightFiles: weights, missingAssets: missing,
            warnings: ["目录是 safetensors 模型候选，未证明已经转换为 MLX 格式；张量、分词器、架构支持和实际生成需运行时验证。"])
    }

    private func regular(_ url: URL) throws -> URLResourceValues {
        // Hugging Face snapshots commonly use local symlinks into a blob cache.
        let values = try url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw InstalledModelError.unreadable }
        let descriptor = try openRegular(url)
        close(descriptor)
        return values
    }

    private func openRegular(_ url: URL) throws -> Int32 {
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_NONBLOCK | O_CLOEXEC) } ?? -1
        }
        guard descriptor >= 0 else { throw InstalledModelError.unreadable }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            close(descriptor)
            throw InstalledModelError.unreadable
        }
        return descriptor
    }

    private func read(_ url: URL, count: Int) throws -> Data {
        let handle = FileHandle(fileDescriptor: try openRegular(url), closeOnDealloc: true)
        defer { try? handle.close() }
        return try handle.read(upToCount: count) ?? Data()
    }

    private func json(_ url: URL) throws -> [String: Any] {
        try Task.checkCancellation()
        let data = try read(url, count: 1_048_577)
        guard data.count <= 1_048_576 else { throw InstalledModelError.limitExceeded }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw InstalledModelError.invalidMetadata }
        return object
    }
}
