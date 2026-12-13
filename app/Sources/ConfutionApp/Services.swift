import Compression
import CryptoKit
import Foundation

// MARK: - Small process helper (used for git / sourcekitten / llama-cli / agent CLIs)

enum ProcessRunner {
    /// Runs a process, feeding optional stdin data and collecting stdout.
    /// Stdin defaults to the null device: several CLIs (codex exec) otherwise
    /// block reading "additional input" from a pipe.
    static func run(
        executable: String,
        arguments: [String],
        workingDirectory: String? = nil,
        environment: [String: String]? = nil,
        stdinData: Data? = nil,
        // Default 300s is the decompiled request timeout (`make_request`
        // @0x1004aab44 / get_session constant group, l\xac\x02 = 300).
        timeoutSeconds: Double = Double(ConfutionConstants.requestTimeoutSeconds)
    ) async -> (status: Int32, stdout: String, stderr: String) {
        await ManagedSubprocess.run(
            executable: executable, arguments: arguments,
            workingDirectory: workingDirectory, environment: environment,
            stdinData: stdinData, timeoutSeconds: timeoutSeconds)
    }

    /// Full ordered, de-duplicated search path for agent CLIs: the current
    /// PATH first, then the well-known directories, then version-manager
    /// glob directories (nvm/fnm/volta/mise) that a GUI launch misses.
    static func expandedDiscoveryDirectories(home: String, pathValue: String?) -> [String] {
        var dirs: [String] = []
        if let pathValue {
            dirs += pathValue.split(separator: ":").map(String.init)
        }
        dirs += ConfutionConstants.agentDiscoveryDirectories.map {
            $0.replacingOccurrences(of: "~", with: home)
        }
        for pattern in ConfutionConstants.agentDiscoveryGlobPatterns {
            dirs += expandGlobPattern(pattern, home: home)
        }
        var seen = Set<String>()
        return dirs.filter { dir in
            !dir.isEmpty && seen.insert(dir).inserted
        }
    }

    /// Expands a pattern with a single `*` path component, e.g.
    /// `~/.nvm/versions/node/*/bin` → every `.../node/<version>/bin`.
    static func expandGlobPattern(_ pattern: String, home: String) -> [String] {
        let expanded = pattern.replacingOccurrences(of: "~", with: home)
        guard let star = expanded.firstIndex(of: "*") else { return [expanded] }
        let prefix = String(expanded[..<star])
        let suffix = String(expanded[expanded.index(after: star)...])
        // The `*` must be a whole path component.
        guard prefix.hasSuffix("/"), suffix.hasPrefix("/") || suffix.isEmpty else { return [] }
        let parent = String(prefix.dropLast())
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: parent) else { return [] }
        return entries.sorted().map { parent + "/" + $0 + suffix }
    }

    static func which(_ name: String, inDirectories dirs: [String]) -> String? {
        let fm = FileManager.default
        for dir in dirs where !dir.isEmpty {
            let candidate = dir.hasSuffix("/") ? dir + name : dir + "/" + name
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    static func which(_ name: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dirs = expandedDiscoveryDirectories(
            home: home,
            pathValue: ProcessInfo.processInfo.environment["PATH"])
        return which(name, inDirectories: dirs)
    }

    static func augmentedEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = expandedDiscoveryDirectories(home: home, pathValue: env["PATH"])
            .joined(separator: ":")
        return env
    }
}

// MARK: - File scanning (find_source_files @0x100c1c048; find_dart_files @0x100b5f430)

enum FileScanner {
    static func isBlacklisted(relativePath: String, rules: [String]) -> Bool {
        let path = "/" + relativePath
        for rule in rules {
            if let regex = try? NSRegularExpression(pattern: rule),
               regex.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil {
                return true
            }
        }
        return false
    }

    /// os.walk + endswith(.m,.mm,.swift array from the original) + blacklist filter.
    /// Symlinked directories are not followed (os.walk default).
    static func scanSourceFiles(root: String, blacklistRules: [String]) -> (files: [SourceFileRef], filtered: Int) {
        scanFiles(root: root, blacklistRules: blacklistRules, extensions: ConfutionConstants.sourceExtensions)
    }

    static func scanFiles(root: String, blacklistRules: [String], extensions: [String]) -> (files: [SourceFileRef], filtered: Int) {
        let fm = FileManager.default
        var files: [SourceFileRef] = []
        var filtered = 0
        guard let enumerator = fm.enumerator(atPath: root) else { return (files, filtered) }
        for case let relative as String in enumerator {
            if relative.split(separator: "/").contains(".confution-backups") { enumerator.skipDescendants(); continue }
            let url = URL(fileURLWithPath: root).appendingPathComponent(relative)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            guard extensions.contains(where: { relative.hasSuffix($0) }) else { continue }
            if isBlacklisted(relativePath: relative, rules: blacklistRules) {
                filtered += 1
                continue
            }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            files.append(SourceFileRef(relativePath: relative, absolutePath: url.path, size: size))
        }
        files.sort { $0.relativePath < $1.relativePath }
        return (files, filtered)
    }

    /// Dart scan: skips the 15 SKIP_DIRS, keeps *.dart minus generated files,
    /// applies the same blacklist filter (verified in constants at 0x1023828ba).
    static func scanDartFiles(root: String, blacklistRules: [String]) -> (files: [SourceFileRef], filtered: Int) {
        let fm = FileManager.default
        var files: [SourceFileRef] = []
        var filtered = 0
        guard let enumerator = fm.enumerator(atPath: root) else { return (files, filtered) }
        for case let relative as String in enumerator {
            let components = relative.split(separator: "/").map(String.init)
            if components.contains(where: { $0 == ".confution-backups" || ConfutionConstants.flutterSkipDirs.contains($0) }) {
                enumerator.skipDescendants()
                continue
            }
            let url = URL(fileURLWithPath: root).appendingPathComponent(relative)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue,
                  relative.hasSuffix(".dart") else { continue }
            if isBlacklisted(relativePath: relative, rules: blacklistRules) {
                filtered += 1
                continue
            }
            if shouldSkipDartFile(url: url) { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            files.append(SourceFileRef(relativePath: relative, absolutePath: url.path, size: size))
        }
        files.sort { $0.relativePath < $1.relativePath }
        return (files, filtered)
    }

    /// file-state: *.g.dart / *.freezed.dart / leading `part of` /
    /// first non-empty line starting with //, import, export or part.
    static func shouldSkipDartFile(url: URL) -> Bool {
        let name = url.lastPathComponent
        if name.hasSuffix(".g.dart") || name.hasSuffix(".freezed.dart") { return true }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return true }
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("part of") { return true }
            if line.hasPrefix("//") || line.hasPrefix("import") || line.hasPrefix("export") || line.hasPrefix("part") {
                return true
            }
            return false
        }
        return false
    }

    static func scanCarriers(root: String) -> [CarrierRef] {
        let fm = FileManager.default
        var carriers: [CarrierRef] = []
        guard let enumerator = fm.enumerator(atPath: root) else { return carriers }
        for case let relative as String in enumerator {
            let url = URL(fileURLWithPath: root).appendingPathComponent(relative)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            let ext = "." + url.pathExtension.lowercased()
            guard ConfutionConstants.stegoUICarrierExtensions.contains(ext) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let inXcassets = relative.contains(".xcassets")
            let safety: String
            if [".json", ".lottie", ".tgs", ".plist", ".svga"].contains(ext) || ConfutionConstants.stegoLowSafetyExtensions.contains(ext) || inXcassets {
                safety = "风险"
            } else if ConfutionConstants.stegoSafeExtensionsManager.contains(ext) {
                safety = "安全"
            } else {
                safety = "中等"
            }
            carriers.append(CarrierRef(
                fileName: url.lastPathComponent, absolutePath: url.path,
                ext: ext, size: size, safety: safety))
        }
        carriers.sort { $0.safetyLevel < $1.safetyLevel || ($0.safetyLevel == $1.safetyLevel && $0.fileName < $1.fileName) }
        return carriers
    }

    static func backupFile(atPath path: String) {
        let dest = path + ConfutionConstants.backupSuffix
        try? FileManager.default.copyItem(atPath: path, toPath: dest)
    }

    static func writeWithBackup(_ text: String, to path: String) throws {
        let original = try Data(contentsOf: URL(fileURLWithPath: path))
        try original.write(to: URL(fileURLWithPath: path + ConfutionConstants.backupSuffix), options: .atomic)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
    }
}

// MARK: - Swift class names (extract_class_names @0x100ca6730)

enum SwiftClassScanner {
    struct FoundClass: Hashable, Sendable {
        let name: String
        let file: String
    }

    /// Original extraction requires SourceKitten; no guessed regex fallback.
    static func extractClasses(in files: [SourceFileRef], minLength: Int) async -> (classes: [FoundClass], usedFallback: Bool) {
        guard let sourcekitten = ProcessRunner.which("sourcekitten") else { return ([], true) }
        var classes: [FoundClass] = []
        var seen = Set<String>()
        for file in files {
            let result = await ProcessRunner.run(executable: sourcekitten,
                arguments: ["structure", "--file", file.absolutePath],
                environment: ProcessRunner.augmentedEnvironment(), timeoutSeconds: 60)
            guard result.status == 0, let data = result.stdout.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            for name in SwiftRenameRules.classNames(in: json, minLength: minLength) where seen.insert(name).inserted {
                classes.append(FoundClass(name: name, file: file.relativePath))
            }
        }
        return (classes, false)
    }

    static func isSystemClass(_ name: String) -> Bool { SwiftRenameRules.isSystemClass(name) }

    /// Neutral word lists for mixed naming (the original sampled word files).
    static let nameWords = [
        "River", "Stone", "Maple", "Harbor", "Willow", "Summit", "Meadow", "Comet",
        "Birch", "Falcon", "Willow", "Marble", "Cedar", "Orbit", "Pebble", "Falcon",
        "Anchor", "Breeze", "Cinder", "Delta", "Ember", "Fable", "Glade", "Haven",
    ]

    static func generatedName(for original: String, prefix: String, seed: Int) -> String {
        var value = seed
        func nextWord() -> String {
            value = (value &* 1103515245 &+ 12345) & 0x7FFFFFFF
            return nameWords[value % nameWords.count]
        }
        var parts = [nextWord(), nextWord()]
        _ = parts.removeLast()
        parts.append(nextWord())
        let joined = prefix + parts.joined()
        return joined == original ? joined + "X" : joined
    }
}

// MARK: - Objective-C method names (_safe_replace_method @0x100c5ac30)

enum OCMethodScanner {
    static let methodPatterns = [
        #"[-+]\s*\([^)]+\)\s*(\w+)(?::\s*\([^)]+\)\s*(\w+))?"#,
        #"@selector\s*\(\s*(\w+)(?::\s*(\w+))?\s*\)"#,
        #"performSelector\s*:\s*@selector\s*\(\s*(\w+)(?::\s*(\w+))?\s*\)"#,
    ]

    static func extractMethodNames(files: [SourceFileRef], filterPrefixes: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for file in files {
            guard let text = try? String(contentsOfFile: file.absolutePath, encoding: .utf8) else { continue }
            for pattern in methodPatterns {
                guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
                for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    guard let range = Range(match.range(at: 1), in: text) else { continue }
                    let name = String(text[range])
                    guard !filterPrefixes.contains(where: { name.hasPrefix($0) }) else { continue }
                    if seen.insert(name).inserted { result.append(name) }
                }
            }
        }
        return result.sorted()
    }

    /// Word-boundary safe replacement, mirroring _safe_replace_method.
    static func safeReplace(in text: String, original: String, replacement: String) -> String {
        let result = text
        // Manual whole-token replacement (word characters are [A-Za-z0-9_]).
        var output = ""
        let index = result.startIndex
        let needle = Array(original)
        let haystack = Array(result)
        var i = 0
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
        while i < haystack.count {
            if haystack[i...].starts(with: needle) {
                let beforeOK = i == 0 || !isWord(haystack[i - 1])
                let afterIdx = i + needle.count
                let afterOK = afterIdx >= haystack.count || !isWord(haystack[afterIdx])
                if beforeOK && afterOK {
                    output += replacement
                    i = afterIdx
                    continue
                }
            }
            output.append(haystack[i])
            i += 1
        }
        _ = index
        return output
    }
}

// MARK: - Pod rename (execute_rename @0x100bff014)

enum PodScanner {
    struct PodInfo: Identifiable, Hashable, Sendable {
        var id: String { name }
        let name: String
        let type: String // 本地 / 远程
        let pathOrVersion: String
        var selected: Bool = true
        var newName: String = ""
    }

    static func parsePodfile(at path: String) -> [PodInfo] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        var pods: [PodInfo] = []
        let pattern = #"pod\s+['"]([^'"]+)['"]([^\n#]*)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let nameRange = Range(match.range(at: 1), in: text),
                  let restRange = Range(match.range(at: 2), in: text) else { continue }
            let name = String(text[nameRange])
            let rest = String(text[restRange])
            let isLocal = rest.contains(":path")
            let pathOrVersion: String
            if let r = try? NSRegularExpression(pattern: #":path\s*=>\s*['"]([^'"]+)['"]"#),
               let m = r.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
               let rr = Range(m.range(at: 1), in: rest) {
                pathOrVersion = String(rest[rr])
            } else if let r = try? NSRegularExpression(pattern: #"['"]([^'"]+)['"]"#),
                      let m = r.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
                      let rr = Range(m.range(at: 1), in: rest) {
                pathOrVersion = String(rest[rr])
            } else {
                pathOrVersion = ""
            }
            pods.append(PodInfo(name: name, type: isLocal ? "本地" : "远程",
                                pathOrVersion: pathOrVersion, selected: isLocal,
                                newName: name))
        }
        return pods
    }

    static func smartName(for original: String, strategy: String, parameter: String) -> String {
        switch strategy {
        case "添加后缀": return original + parameter
        case "替换部分字符":
            let parts = parameter.components(separatedBy: "->")
            guard parts.count == 2 else { return original }
            return original.replacingOccurrences(of: parts[0], with: parts[1])
        default: return parameter + original // 添加前缀 (default example MC)
        }
    }
}

// MARK: - Code injection (base_strategy.__init__ @0x100443498)

enum CodeInjector {
    struct Settings: Sendable {
        var ratio: Int = ConfutionConstants.injectionRatioDefault
        var complexity: Int = ConfutionConstants.injectionComplexityDefault
        var position: String = "方法开始"
        var deadCode: Bool = true
        var flatten: Bool = true
        var randomized: Bool = true
        var filterPatterns: [String] = ConfutionConstants.injectionDefaultFilterPatterns
    }

    static func snippet(settings: Settings, methodIndex: Int, seed: Int) -> String {
        InjectionRules.snippet(settings: settings, methodIndex: methodIndex, seed: seed)
    }

    static func inject(into text: String, settings: Settings, seed: Int) -> (String, Int, Int) {
        InjectionRules.inject(into: text, settings: settings, seed: seed)
    }
}

// MARK: - Steganography (prepare_payload @0x1004b7cb4, split_data, _xor_encrypt, carrier format)

enum StegoCore {
    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func xorCrypt(data: Data, key: String) -> Data {
        let keyBytes = Array(key.utf8)
        guard !keyBytes.isEmpty else { return data }
        var out = Data(capacity: data.count)
        for (index, byte) in data.enumerated() {
            out.append(byte ^ keyBytes[index % keyBytes.count])
        }
        return out
    }

    static func zlibCompress(_ data: Data) -> Data? {
        guard !data.isEmpty else { return Data() }
        var compressed = Data()
        var failed = false
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
            UnsafeMutableRawPointer(stream).initializeMemory(as: UInt8.self, repeating: 0, count: MemoryLayout<compression_stream>.stride)
            defer { stream.deallocate() }
            stream.pointee.dst_size = 0
            guard compression_stream_init(stream, COMPRESSION_STREAM_ENCODE, COMPRESSION_ZLIB) != COMPRESSION_STATUS_ERROR else {
                failed = true
                return
            }
            defer { compression_stream_destroy(stream) }
            stream.pointee.src_ptr = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            stream.pointee.src_size = data.count
            let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64 * 1024)
            defer { dstBuffer.deallocate() }
            while true {
                stream.pointee.dst_ptr = dstBuffer
                stream.pointee.dst_size = 64 * 1024
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                if status == COMPRESSION_STATUS_ERROR { failed = true; break }
                let produced = 64 * 1024 - stream.pointee.dst_size
                if produced > 0 {
                    compressed.append(contentsOf: UnsafeBufferPointer(start: dstBuffer, count: produced))
                }
                if status == COMPRESSION_STATUS_END { break }
                if produced == 0 && stream.pointee.src_size == 0 { break }
            }
        }
        return failed ? nil : compressed
    }

    static func zlibDecompress(_ data: Data) -> Data? {
        guard !data.isEmpty else { return Data() }
        var output = Data()
        var failed = false
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
            UnsafeMutableRawPointer(stream).initializeMemory(as: UInt8.self, repeating: 0, count: MemoryLayout<compression_stream>.stride)
            defer { stream.deallocate() }
            stream.pointee.dst_size = 0
            guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) != COMPRESSION_STATUS_ERROR else {
                failed = true
                return
            }
            defer { compression_stream_destroy(stream) }
            stream.pointee.src_ptr = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            stream.pointee.src_size = data.count
            let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64 * 1024)
            defer { dstBuffer.deallocate() }
            while true {
                stream.pointee.dst_ptr = dstBuffer
                stream.pointee.dst_size = 64 * 1024
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                if status == COMPRESSION_STATUS_ERROR { failed = true; break }
                let produced = 64 * 1024 - stream.pointee.dst_size
                if produced > 0 {
                    output.append(contentsOf: UnsafeBufferPointer(start: dstBuffer, count: produced))
                }
                if status == COMPRESSION_STATUS_END { break }
                if produced == 0 && stream.pointee.src_size == 0 { break }
            }
        }
        return failed ? nil : output
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc >> 1) ^ (0xEDB88320 & (0 &- (crc & 1)))
            }
        }
        return crc ^ 0xFFFFFFFF
    }

    static func be32(_ value: UInt32) -> [UInt8] {
        [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }
    static func be16(_ value: UInt16) -> [UInt8] {
        [UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }
    static func readBE32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16) | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }
    static func readBE16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }

    /// prepare_payload: read -> sha256 (recorded by caller) -> zlib(level 6) -> xor.
    static func preparePayload(sourcePath: String, key: String, compress: Bool, encrypt: Bool) throws -> (data: Data, sha256: String, originalSize: Int) {
        let raw = try Data(contentsOf: URL(fileURLWithPath: sourcePath))
        let hash = sha256Hex(of: raw)
        var processed = raw
        if compress {
            guard let c = zlibCompress(raw) else { throw StegoError.compressFailed }
            processed = c
        }
        if encrypt {
            processed = xorCrypt(data: processed, key: key)
        }
        return (processed, hash, raw.count)
    }

    /// split_data: simple sequential slicing with chunk ids.
    static func splitData(_ data: Data, chunkSize: Int) -> [(id: Int, data: Data)] {
        guard chunkSize > 0 else { return [(0, data)] }
        var result: [(Int, Data)] = []
        var id = 0
        var offset = 0
        while offset < data.count {
            let end = min(offset + chunkSize, data.count)
            result.append((id, data.subdata(in: offset..<end)))
            id += 1
            offset = end
        }
        if result.isEmpty { result.append((0, Data())) }
        return result
    }

    /// _allocate_chunks: even round-robin distribution to carriers.
    static func allocate(chunks: [(id: Int, data: Data)], to carriers: [String]) -> [String: [(id: Int, data: Data)]] {
        var allocation: [String: [(id: Int, data: Data)]] = [:]
        for path in carriers { allocation[path] = [] }
        guard !carriers.isEmpty else { return allocation }
        for (index, chunk) in chunks.enumerated() {
            allocation[carriers[index % carriers.count], default: []].append(chunk)
        }
        return allocation
    }

    static func carrierPayload(totalChunks: Int, chunks: [(id: Int, data: Data)]) throws -> Data {
        guard totalChunks > 0, UInt32(exactly: totalChunks) != nil,
              UInt16(exactly: chunks.count) != nil, chunks.count <= totalChunks else {
            throw StegoError.invalidChunks
        }
        var ids = Set<Int>()
        for chunk in chunks {
            guard chunk.id >= 0, chunk.id < totalChunks, ids.insert(chunk.id).inserted,
                  UInt32(exactly: chunk.data.count) != nil else { throw StegoError.invalidChunks }
        }
        var payload = Data(ConfutionConstants.stegoMarker)
        payload.append(contentsOf: be32(UInt32(totalChunks)))
        payload.append(contentsOf: be16(UInt16(chunks.count)))
        for chunk in chunks {
            payload.append(contentsOf: be32(UInt32(chunk.id)))
            payload.append(contentsOf: be32(UInt32(chunk.data.count)))
            payload.append(chunk.data)
        }
        payload.append(contentsOf: be32(crc32(payload)))
        return payload
    }

    /// Legacy carrier bytes are unchanged. A candidate must describe a complete
    /// footer ending at EOF and pass its CRC, so marker bytes inside a chunk
    /// cannot be mistaken for the outer header.
    static func extractChunks(from data: Data) throws -> (chunks: [(id: Int, data: Data)], total: Int) {
        let bytes = [UInt8](data)
        let marker = ConfutionConstants.stegoMarker
        guard bytes.count >= marker.count else { throw StegoError.noMarker }
        var sawMarker = false
        var lastError: any Error = StegoError.truncated
        for start in 0...(bytes.count - marker.count) {
            guard bytes[start..<(start + marker.count)].elementsEqual(marker) else { continue }
            sawMarker = true
            do { return try parseCarrier(bytes, start: start) }
            catch { lastError = error }
        }
        if sawMarker { throw lastError }
        throw StegoError.noMarker
    }

    private static func parseCarrier(_ bytes: [UInt8], start: Int) throws -> (chunks: [(id: Int, data: Data)], total: Int) {
        var cursor = start + ConfutionConstants.stegoMarker.count
        guard bytes.count - cursor >= 10 else { throw StegoError.truncated }
        let total = Int(readBE32(bytes, at: cursor)); cursor += 4
        let count = Int(readBE16(bytes, at: cursor)); cursor += 2
        guard total > 0, count <= total else { throw StegoError.invalidChunks }
        var chunks: [(id: Int, data: Data)] = []
        var ids = Set<Int>()
        for _ in 0..<count {
            guard bytes.count - cursor >= 12 else { throw StegoError.truncated }
            let id = Int(readBE32(bytes, at: cursor)); cursor += 4
            let length = Int(readBE32(bytes, at: cursor)); cursor += 4
            guard length <= bytes.count - cursor - 4 else { throw StegoError.truncated }
            guard id < total, ids.insert(id).inserted else { throw StegoError.invalidChunks }
            chunks.append((id, Data(bytes[cursor..<(cursor + length)])))
            cursor += length
        }
        guard bytes.count - cursor == 4 else { throw StegoError.truncated }
        guard crc32(Data(bytes[start..<cursor])) == readBE32(bytes, at: cursor) else {
            throw StegoError.checksumMismatch
        }
        return (chunks, total)
    }

    static func reassemble(carriers: [(chunks: [(id: Int, data: Data)], total: Int)],
                           key: String, decompress: Bool, decrypt: Bool,
                           expectedSHA256: String? = nil, expectedOriginalSize: Int? = nil) throws -> Data {
        guard let total = carriers.first?.total, total > 0,
              carriers.allSatisfy({ $0.total == total }) else { throw StegoError.invalidChunks }
        let chunks = carriers.flatMap(\.chunks)
        guard chunks.count == total else { throw StegoError.invalidChunks }
        let data = try reassemble(chunks: chunks, key: key, decompress: decompress, decrypt: decrypt)
        if let expectedSHA256, sha256Hex(of: data).caseInsensitiveCompare(expectedSHA256) != .orderedSame {
            throw StegoError.digestMismatch
        }
        if let expectedOriginalSize, data.count != expectedOriginalSize { throw StegoError.digestMismatch }
        return data
    }

    /// Convenience for callers with a complete in-memory chunk set. Carrier
    /// extraction must use the overload retaining each declared total.
    static func reassemble(chunks: [(id: Int, data: Data)], key: String, decompress: Bool, decrypt: Bool) throws -> Data {
        let sorted = chunks.sorted { $0.id < $1.id }
        guard !sorted.isEmpty, sorted.enumerated().allSatisfy({ $0.offset == $0.element.id }) else {
            throw StegoError.invalidChunks
        }
        var data = Data()
        for chunk in sorted { data.append(chunk.data) }
        if decrypt { data = xorCrypt(data: data, key: key) }
        if decompress {
            guard let d = zlibDecompress(data) else { throw StegoError.decompressFailed }
            data = d
        }
        return data
    }

}

enum StegoError: Error, LocalizedError {
    case noMarker
    case truncated
    case invalidChunks
    case checksumMismatch
    case digestMismatch
    case compressFailed
    case decompressFailed
    var errorDescription: String? {
        switch self {
        case .noMarker: return "未找到隐写标记（该文件没有本工具写入的数据）"
        case .truncated: return "隐写数据不完整（文件可能被截断）"
        case .invalidChunks: return "隐写分片数量、编号或总数无效（可能缺片、重复或混合负载）"
        case .checksumMismatch: return "隐写数据 CRC 校验失败"
        case .digestMismatch: return "提取数据与清单摘要或原始大小不一致"
        case .compressFailed: return "压缩失败"
        case .decompressFailed: return "解压失败"
        }
    }
}

// MARK: - Git incremental scan

enum GitScanner {
    static func changedFiles(projectPath: String, baseCommit: String) async -> [String] {
        let git = ProcessRunner.which("git") ?? "/usr/bin/git"
        let env = ProcessRunner.augmentedEnvironment()
        let base = baseCommit.isEmpty ? "HEAD~1" : baseCommit
        // Prefer working-tree status; fall back to base..HEAD diff names.
        var result = await ProcessRunner.run(
            executable: git, arguments: ["-C", projectPath, "status", "--porcelain"],
            environment: env, timeoutSeconds: 60)
        var names: [String] = []
        if result.status == 0 {
            for line in result.stdout.components(separatedBy: "\n") where !line.isEmpty {
                let trimmed = line.dropFirst(min(3, line.count))
                names.append(String(trimmed).trimmingCharacters(in: .whitespaces))
            }
        }
        if names.isEmpty {
            result = await ProcessRunner.run(
                executable: git, arguments: ["-C", projectPath, "diff", "--name-only", "\(base)...HEAD"],
                environment: env, timeoutSeconds: 60)
            if result.status == 0 {
                names = result.stdout.components(separatedBy: "\n").filter { !$0.isEmpty }
            }
        }
        return names
    }

    static func diffText(projectPath: String, baseCommit: String, file: String) async -> String {
        let git = ProcessRunner.which("git") ?? "/usr/bin/git"
        let env = ProcessRunner.augmentedEnvironment()
        let base = baseCommit.isEmpty ? "HEAD~1" : baseCommit
        var result = await ProcessRunner.run(
            executable: git, arguments: ["-C", projectPath, "diff", base, "--", file],
            environment: env, timeoutSeconds: 60)
        if result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result = await ProcessRunner.run(
                executable: git, arguments: ["-C", projectPath, "diff", "--", file],
                environment: env, timeoutSeconds: 60)
        }
        return result.stdout.isEmpty ? result.stderr : result.stdout
    }
}
