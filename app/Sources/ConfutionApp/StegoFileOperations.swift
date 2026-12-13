import Foundation

enum StegoFileOperations {
    struct Manifest: Codable, Sendable {
        let magic: String
        let compressed: Bool
        let encrypted: Bool
        let sha256: String
        let originalSize: Int
        let chunkSize: Int
        let totalChunks: Int
        let carriers: [String]
        let originalName: String
        let carrierSHA256: [String: String]?

        init(magic: String, compressed: Bool, encrypted: Bool, sha256: String, originalSize: Int,
             chunkSize: Int, totalChunks: Int, carriers: [String], originalName: String,
             carrierSHA256: [String: String]? = nil) {
            self.magic = magic; self.compressed = compressed; self.encrypted = encrypted
            self.sha256 = sha256; self.originalSize = originalSize; self.chunkSize = chunkSize
            self.totalChunks = totalChunks; self.carriers = carriers; self.originalName = originalName
            self.carrierSHA256 = carrierSHA256
        }

        private enum CodingKeys: String, CodingKey {
            case magic, compressed, encrypted, sha256, originalSize, chunkSize, totalChunks, carriers, originalName, carrierSHA256
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            magic = try values.decode(String.self, forKey: .magic)
            compressed = try values.decode(Bool.self, forKey: .compressed)
            encrypted = try values.decode(Bool.self, forKey: .encrypted)
            sha256 = try values.decode(String.self, forKey: .sha256)
            originalSize = try values.decode(Int.self, forKey: .originalSize)
            chunkSize = try values.decode(Int.self, forKey: .chunkSize)
            totalChunks = try values.decodeIfPresent(Int.self, forKey: .totalChunks) ?? 0
            carriers = try values.decode([String].self, forKey: .carriers)
            originalName = try values.decodeIfPresent(String.self, forKey: .originalName) ?? "payload.bin"
            carrierSHA256 = try values.decodeIfPresent([String: String].self, forKey: .carrierSHA256)
        }
    }

    struct Embedding: Sendable {
        let manifest: Manifest
        let manifestPaths: [String]
        let backupDirectory: String
    }

    private static func readCarrier(_ path: String) throws -> Data {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard url.resolvingSymlinksInPath() == url,
              (try FileManager.default.attributesOfItem(atPath: path))[.type] as? FileAttributeType == .typeRegular,
              FileManager.default.isReadableFile(atPath: path) else {
            throw APIClientError.other("载体不是可读普通文件：\(url.lastPathComponent)")
        }
        return try Data(contentsOf: url)
    }

    static func embed(source: String, carriers: [String], key: String, compress: Bool, encrypt: Bool, chunkSize: Int) throws -> Embedding {
        try Task.checkCancellation()
        guard chunkSize > 0 else { throw APIClientError.other("分片大小必须大于 0") }
        let paths = Array(Set(carriers.map { URL(fileURLWithPath: $0).standardizedFileURL.path })).sorted()
        guard !paths.isEmpty else { throw APIClientError.other("未选择载体") }
        let sourceURL = URL(fileURLWithPath: source).standardizedFileURL
        let physicalSource = sourceURL.resolvingSymlinksInPath()
        guard !paths.contains(where: { URL(fileURLWithPath: $0).resolvingSymlinksInPath() == physicalSource }) else {
            throw APIClientError.other("源文件不能同时作为载体")
        }
        var originals: [String: Data] = [:]
        for path in paths {
            try Task.checkCancellation()
            guard ConfutionConstants.stegoAppendCompatibleExtensions.contains("." + URL(fileURLWithPath: path).pathExtension.lowercased()) else {
                throw APIClientError.other("此载体格式不支持二进制追加，请使用 DAT/BIN；未修改文件：\(URL(fileURLWithPath: path).lastPathComponent)")
            }
            originals[path] = try readCarrier(path)
        }
        let prepared = try StegoCore.preparePayload(sourcePath: source, key: key, compress: compress, encrypt: encrypt)
        let chunks = StegoCore.splitData(prepared.data, chunkSize: chunkSize)
        guard !chunks.isEmpty else { throw APIClientError.other("源文件为空，未生成分片") }
        let allocation = StegoCore.allocate(chunks: chunks, to: paths)
        var updates: [String: Data] = [:]
        for path in paths {
            guard let parts = allocation[path], !parts.isEmpty, let original = originals[path] else { continue }
            updates[path] = original + (try StegoCore.carrierPayload(totalChunks: chunks.count, chunks: parts))
        }
        let used = updates.keys.sorted()
        let manifest = Manifest(magic: "STEG_V2", compressed: compress, encrypted: encrypt,
            sha256: prepared.sha256, originalSize: prepared.originalSize, chunkSize: chunkSize,
            totalChunks: chunks.count, carriers: used, originalName: sourceURL.lastPathComponent,
            carrierSHA256: updates.mapValues { StegoCore.sha256Hex(of: $0) })
        let manifestData = try JSONEncoder().encode(manifest)
        let directories = Set(used.map { URL(fileURLWithPath: $0).deletingLastPathComponent() } + [sourceURL.deletingLastPathComponent()])
        let manifests = directories.map { $0.appendingPathComponent("steg-manifest.json") }.sorted { $0.path < $1.path }
        // An existing payload must be handled deliberately rather than silently
        // replacing its only manifest (and losing its extraction settings).
        guard manifests.allSatisfy({ !FileManager.default.fileExists(atPath: $0.path) }) else {
            throw APIClientError.other("目录已有隐写清单，请先提取或移至独立目录后再写入")
        }
        let backup = sourceURL.deletingLastPathComponent().appendingPathComponent(".confution-backups/stego-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        for (index, path) in used.enumerated() {
            try Task.checkCancellation()
            guard let original = originals[path] else { continue }
            let target = backup.appendingPathComponent("carrier-\(index).original")
            try original.write(to: target, options: .withoutOverwriting)
            guard try Data(contentsOf: target) == original else { throw APIClientError.other("载体备份校验失败") }
        }
        try JSONEncoder().encode(used).write(to: backup.appendingPathComponent("paths.json"), options: .atomic)
        var written: [String] = [], writtenManifests: [URL] = []
        do {
            for path in used {
                try Task.checkCancellation()
                guard try readCarrier(path) == originals[path], let update = updates[path] else {
                    throw APIClientError.other("载体在准备期间已被修改，停止写入")
                }
                try update.write(to: URL(fileURLWithPath: path), options: .atomic)
                written.append(path)
            }
            for url in manifests {
                try Task.checkCancellation()
                try manifestData.write(to: url, options: .withoutOverwriting)
                writtenManifests.append(url)
            }
        } catch {
            var restorationIssues: [String] = []
            for path in written.reversed() {
                do {
                    guard try readCarrier(path) == updates[path], let original = originals[path] else {
                        throw APIClientError.other("载体又被修改，保留备份供手动恢复")
                    }
                    try original.write(to: URL(fileURLWithPath: path), options: .atomic)
                } catch { restorationIssues.append("\(path)：\(error.localizedDescription)") }
            }
            for url in writtenManifests { try? FileManager.default.removeItem(at: url) }
            if !restorationIssues.isEmpty {
                throw APIClientError.other("操作未完成；恢复问题：\(restorationIssues.joined(separator: "；"))。原文备份：\(backup.path)")
            }
            throw error
        }
        return Embedding(manifest: manifest, manifestPaths: manifests.map(\.path), backupDirectory: backup.path)
    }

    static func extract(carriers: [String], source: String, key: String) throws -> (path: String, count: Int, sha256: String) {
        try Task.checkCancellation()
        let paths = Array(Set(carriers.map { URL(fileURLWithPath: $0).standardizedFileURL.path })).sorted()
        guard !paths.isEmpty else { throw APIClientError.other("未选择载体") }
        let directories = Set(paths.map { URL(fileURLWithPath: $0).deletingLastPathComponent() } +
            (source.isEmpty ? [] : [URL(fileURLWithPath: source).deletingLastPathComponent()]))
        guard directories.count <= 256 else { throw APIClientError.other("清单目录过多，请缩小载体选择范围（最多 256 个目录）") }
        var marked: [MarkedCarrier] = []
        for path in paths {
            try Task.checkCancellation()
            let data = try readCarrier(path)
            do {
                let part = try StegoCore.extractChunks(from: data)
                marked.append(.init(path: path, digest: StegoCore.sha256Hex(of: data), chunks: part.chunks, total: part.total))
            } catch StegoError.noMarker {
                // The original selection may include carriers that received no
                // chunks. A malformed marked carrier is never ignored here.
                continue
            }
        }
        guard let first = marked.first else { throw StegoError.noMarker }
        var manifests: [Manifest] = []
        var manifestBytes = 0
        for directory in directories.sorted(by: { $0.path < $1.path }) {
            try Task.checkCancellation()
            let url = directory.appendingPathComponent("steg-manifest.json")
            if FileManager.default.fileExists(atPath: url.path) {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                guard let size = attributes[.size] as? NSNumber, size.int64Value > 0, size.int64Value <= 4 * 1024 * 1024 else {
                    throw APIClientError.other("隐写清单过大或为空（上限 4 MiB），未提取")
                }
                guard Int64(manifestBytes) + size.int64Value <= 16 * 1024 * 1024 else {
                    throw APIClientError.other("所选隐写清单合计超过 16 MiB，请缩小选择范围")
                }
                let bytes = try readCarrier(url.path)
                guard bytes.count <= 4 * 1024 * 1024 else { throw APIClientError.other("隐写清单超过 4 MiB") }
                manifestBytes += bytes.count
                guard manifestBytes <= 16 * 1024 * 1024 else { throw APIClientError.other("所选隐写清单合计超过 16 MiB") }
                let manifest = try JSONDecoder().decode(Manifest.self, from: bytes)
                try validate(manifest)
                if matches(manifest, marked: marked) { manifests.append(manifest) }
            }
        }
        guard let manifest = manifests.first,
              manifests.allSatisfy({ $0.sha256 == manifest.sha256 && $0.totalChunks == manifest.totalChunks &&
                  $0.encrypted == manifest.encrypted && $0.compressed == manifest.compressed && $0.originalSize == manifest.originalSize }) else {
            throw APIClientError.other("缺少匹配的隐写清单或选中了不同负载，请选择清单中的全部载体；未输出未校验数据")
        }
        if manifest.totalChunks > 0 && marked.contains(where: { $0.total != manifest.totalChunks }) {
            throw APIClientError.other("载体与清单的分片总数不一致")
        }
        let parts = marked.map { (chunks: $0.chunks, total: $0.total) }
        let data = try StegoCore.reassemble(carriers: parts, key: key, decompress: manifest.compressed, decrypt: manifest.encrypted,
            expectedSHA256: manifest.sha256, expectedOriginalSize: manifest.originalSize)
        try Task.checkCancellation()
        let name = URL(fileURLWithPath: manifest.originalName).lastPathComponent
        let output = URL(fileURLWithPath: first.path).deletingLastPathComponent().appendingPathComponent("restored-" + name)
        try data.write(to: output, options: .withoutOverwriting)
        return (output.path, data.count, StegoCore.sha256Hex(of: data))
    }

    private struct MarkedCarrier {
        let path: String
        let digest: String
        let chunks: [(id: Int, data: Data)]
        let total: Int
    }

    private static func validDigest(_ digest: String) -> Bool {
        digest.count == 64 && digest.allSatisfy(\.isHexDigit)
    }

    private static func validate(_ manifest: Manifest) throws {
        guard manifest.magic == "STEG_V2", validDigest(manifest.sha256), manifest.originalSize >= 0,
              manifest.chunkSize > 0, manifest.totalChunks >= 0, !manifest.carriers.isEmpty,
              Set(manifest.carriers).count == manifest.carriers.count else {
            throw APIClientError.other("隐写清单缺少有效的原文摘要或包含无效字段，未提取")
        }
        if let hashes = manifest.carrierSHA256 {
            guard Set(hashes.keys) == Set(manifest.carriers), hashes.values.allSatisfy(validDigest),
                  Set(hashes.values.map { $0.lowercased() }).count == hashes.count else {
                throw APIClientError.other("清单的载体摘要缺失、重复或无效，未提取")
            }
        }
    }

    private static func matches(_ manifest: Manifest, marked: [MarkedCarrier]) -> Bool {
        if let hashes = manifest.carrierSHA256 {
            let actual = marked.map(\.digest)
            // Count as well as set equality rejects copied carriers and extra
            // marked payloads. Full-file digests allow relocation and renaming.
            return actual.count == hashes.count && Set(actual).count == actual.count &&
                Set(actual) == Set(hashes.values.map { $0.lowercased() })
        }
        // Legacy manifests recorded paths but no carrier digests or total.
        // Accept exact paths or unambiguous basenames, then prove completeness
        // and the original SHA-256 before creating an output file.
        let expected = manifest.carriers.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        var matched = Set<String>()
        for carrier in marked {
            let candidates: [String]
            if expected.contains(carrier.path) { candidates = [carrier.path] }
            else {
                let name = URL(fileURLWithPath: carrier.path).lastPathComponent
                candidates = expected.filter { URL(fileURLWithPath: $0).lastPathComponent == name }
                guard marked.filter({ URL(fileURLWithPath: $0.path).lastPathComponent == name }).count == 1 else { return false }
            }
            guard candidates.count == 1, let candidate = candidates.first, matched.insert(candidate).inserted else { return false }
        }
        return !matched.isEmpty
    }
}
