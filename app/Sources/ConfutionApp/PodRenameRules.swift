import Foundation
import Darwin

enum PodRenameRules {
    struct Move: Codable, Sendable {
        let from: String
        let to: String
    }

    struct Result: Sendable {
        let renamedPods: Int
        let changedFiles: [String]
        let moves: [Move]
        let backupDirectory: String?
        let logs: [String]
    }

    enum RenameError: LocalizedError {
        case invalid(String)
        case collision(String)
        case transaction(String, backup: String, rollbackErrors: [String])

        var errorDescription: String? {
            switch self {
            case .invalid(let message): return message
            case .collision(let path): return "Pod 改名目标已存在或冲突：\(path)"
            case .transaction(let message, let backup, let rollbackErrors):
                let rollback = rollbackErrors.isEmpty ? "已恢复本次修改。" : "恢复失败：" + rollbackErrors.joined(separator: "；")
                return "Pod 改名失败：\(message)。\(rollback)备份：\(backup)"
            }
        }
    }

    private struct Source {
        let old: URL
        let new: URL
        let oldName: String
        let newName: String
    }

    private struct Edit {
        let path: URL
        let before: Data
        let after: Data
    }

    private static let ignoredDirectories: Set<String> = [".git", "Pods", ".svn", "Carthage", ".confution-backups"]
    private static let ignoredSuffixes = [".framework", ".xcframework", ".bundle"]
    private static let sourceExtensions: Set<String> = ["c", "hpp", "h", "pch", "swift", "mm", "cpp", "m"]
    private static let textExtensions = sourceExtensions.union(["pbxproj", "xcconfig", "podspec"])

    static func execute(root: String, pods: [PodScanner.PodInfo]) throws -> Result {
        let targets = pods.filter { $0.type == "本地" && $0.selected && !$0.newName.isEmpty && $0.newName != $0.name }
        guard !targets.isEmpty else {
            return Result(renamedPods: 0, changedFiles: [], moves: [], backupDirectory: nil, logs: ["没有待重命名的本地 Pod；远程 Pod 保持只读。"])
        }
        let fm = FileManager.default
        let project = try canonicalURL(URL(fileURLWithPath: root, isDirectory: true))
        guard fm.fileExists(atPath: project.path), !root.isEmpty else { throw RenameError.invalid("项目目录不存在。") }
        let podfile = project.appendingPathComponent("Podfile")
        let originalPodfile = try String(contentsOf: podfile, encoding: .utf8)
        var mapping: [String: String] = [:]
        var destinations = Set<String>()
        var sources: [Source] = []
        var pathUpdates: [String: String] = [:]
        for pod in targets {
            guard validName(pod.name), validName(pod.newName), !pod.pathOrVersion.isEmpty else {
                throw RenameError.invalid("本地 Pod 名称或路径无效：\(pod.name)")
            }
            guard mapping[pod.name] == nil, destinations.insert(pod.newName.lowercased()).inserted else {
                throw RenameError.invalid("本地 Pod 名称映射重复：\(pod.name) → \(pod.newName)")
            }
            guard !pods.contains(where: { $0.name.caseInsensitiveCompare(pod.newName) == .orderedSame }) else {
                throw RenameError.collision(pod.newName)
            }
            mapping[pod.name] = pod.newName
            let declaredSource = resolvedPath(pod.pathOrVersion, relativeTo: project)
            let values = try declaredSource.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let old = try canonicalURL(declaredSource)
            guard values.isDirectory == true, values.isSymbolicLink != true,
                  !isWithin(project, old), old != project else {
                throw RenameError.invalid("本地 Pod 必须指向独立的真实目录：\(old.path)")
            }
            let destination = try canonicalURL(localDestination(old: old, oldName: pod.name, newName: pod.newName))
            sources.append(Source(old: old, new: destination, oldName: pod.name, newName: pod.newName))
            pathUpdates[pod.pathOrVersion] = displayedPath(destination, relativeTo: project, like: pod.pathOrVersion)
            // Installed copies are a separate operation from the local :path source.
            let installed = project.appendingPathComponent("Pods").appendingPathComponent(pod.name)
            if installed != old && fm.fileExists(atPath: installed.path) {
                let installedValues = try installed.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard installedValues.isDirectory == true, installedValues.isSymbolicLink != true else {
                    throw RenameError.invalid("已安装 Pod 目录为链接或不是目录：\(installed.path)")
                }
                sources.append(Source(old: installed, new: installed.deletingLastPathComponent().appendingPathComponent(pod.newName), oldName: pod.name, newName: pod.newName))
            }
        }
        for (index, source) in sources.enumerated() {
            guard !fm.fileExists(atPath: source.new.path), source.old != source.new,
                  !isWithin(source.new, source.old), !isWithin(source.old, source.new) else {
                throw RenameError.collision(source.new.path)
            }
            for other in sources.dropFirst(index + 1) {
                if isWithin(source.old, other.old) || isWithin(other.old, source.old) ||
                    source.new.path.lowercased() == other.new.path.lowercased() ||
                    isWithin(source.new, other.old) || isWithin(other.new, source.old) {
                    throw RenameError.invalid("本地 Pod 源目录或目标目录重叠：\(source.old.path)、\(other.old.path)")
                }
            }
            try validateDestinationParents(source.new, excluding: source.old)
        }

        var files = Set<URL>()
        var moves: [Move] = []
        for source in sources {
            let tree = try entries(in: source.old)
            files.formUnion(tree.files)
            for directory in tree.directories where directory.lastPathComponent == source.oldName {
                moves.append(Move(from: directory.path, to: directory.deletingLastPathComponent().appendingPathComponent(source.newName).path))
            }
            for file in tree.files {
                let ext = file.pathExtension
                if (sourceExtensions.contains(ext) || ext == "podspec"),
                   file.deletingPathExtension().lastPathComponent.contains(source.oldName) {
                    let basename = file.deletingPathExtension().lastPathComponent.replacingOccurrences(of: source.oldName, with: source.newName)
                    moves.append(Move(from: file.path, to: file.deletingLastPathComponent().appendingPathComponent(basename + "." + ext).path))
                }
            }
            moves.append(Move(from: source.old.path, to: source.new.path))
        }
        files.formUnion(try entries(in: project).files)
        files.insert(podfile)
        // Children move first, so every recorded source path still exists when used.
        moves.sort { lhs, rhs in
            let leftDepth = URL(fileURLWithPath: lhs.from).pathComponents.count
            let rightDepth = URL(fileURLWithPath: rhs.from).pathComponents.count
            return leftDepth == rightDepth ? lhs.from < rhs.from : leftDepth > rightDepth
        }
        var moveTargets = Set<String>()
        for move in moves {
            guard !fm.fileExists(atPath: move.to), moveTargets.insert(move.to.lowercased()).inserted else {
                throw RenameError.collision(move.to)
            }
        }
        var edits: [Edit] = []
        for file in files.sorted(by: { $0.path < $1.path }) {
            guard file == podfile || textExtensions.contains(file.pathExtension) else { continue }
            let data = try Data(contentsOf: file)
            guard let text = String(data: data, encoding: .utf8) else {
                throw RenameError.invalid("Pod 引用文件不是 UTF-8 文本：\(file.path)")
            }
            let updated: String
            if file == podfile {
                updated = try replacePodfile(originalPodfile, mapping: mapping, paths: pathUpdates)
            } else {
                updated = try replaceReferences(text, extension: file.pathExtension, mapping: mapping)
            }
            if updated != text { edits.append(Edit(path: file, before: data, after: Data(updated.utf8))) }
        }

        let backup = project.appendingPathComponent(".confution-backups/pod-rename-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
        // The entire preflight and every backup finish before the first mutation.
        for (index, source) in sources.enumerated() {
            try fm.copyItem(at: source.old, to: backup.appendingPathComponent("source-\(index)"))
        }
        for (index, edit) in edits.enumerated() {
            try edit.before.write(to: backup.appendingPathComponent("file-\(index)"), options: .atomic)
        }
        let manifest = BackupManifest(sources: sources.map { Move(from: $0.old.path, to: $0.new.path) }, files: edits.map { $0.path.path }, moves: moves)
        try JSONEncoder().encode(manifest).write(to: backup.appendingPathComponent("manifest.json"), options: .atomic)
        var written: [Edit] = []
        var moved: [Move] = []
        var createdParents: [URL] = []
        do {
            for edit in edits {
                try edit.after.write(to: edit.path, options: .atomic)
                written.append(edit)
            }
            for move in moves {
                let parent = URL(fileURLWithPath: move.to).deletingLastPathComponent()
                try createParents(parent, created: &createdParents)
                try fm.moveItem(atPath: move.from, toPath: move.to)
                moved.append(move)
            }
        } catch {
            var errors: [String] = []
            for move in moved.reversed() {
                do { try fm.moveItem(atPath: move.to, toPath: move.from) }
                catch { errors.append("\(move.to)：\(error.localizedDescription)") }
            }
            for edit in written.reversed() {
                do { try edit.before.write(to: edit.path, options: .atomic) }
                catch { errors.append("\(edit.path.path)：\(error.localizedDescription)") }
            }
            for directory in createdParents.reversed() {
                do { try fm.removeItem(at: directory) }
                catch { errors.append("\(directory.path)：\(error.localizedDescription)") }
            }
            throw RenameError.transaction(error.localizedDescription, backup: backup.path, rollbackErrors: errors)
        }
        let finalFiles = edits.map { edit in
            moves.reduce(edit.path.path) { path, move in
                path == move.from || path.hasPrefix(move.from + "/") ? move.to + path.dropFirst(move.from.count) : path
            }
        }
        return Result(renamedPods: targets.count, changedFiles: finalFiles, moves: moves, backupDirectory: backup.path, logs: [
            "已重命名 \(targets.count) 个本地 Pod，更新 \(edits.count) 个引用文件、移动 \(moves.count) 个文件或目录。",
            "备份：\(backup.path)",
            "下一步：重新生成 CocoaPods 依赖并编译工程验证。"
        ])
    }

    private struct BackupManifest: Codable {
        let sources: [Move]
        let files: [String]
        let moves: [Move]
    }

    private static func validName(_ name: String) -> Bool {
        name.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil
    }

    private static func resolvedPath(_ path: String, relativeTo root: URL) -> URL {
        (path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)).standardizedFileURL
    }

    /// Directory enumeration may return /private/var while Foundation URL
    /// standardization returns /var. Use the filesystem's canonical prefix
    /// consistently for preflight comparisons and final changed-file paths.
    private static func canonicalURL(_ url: URL) throws -> URL {
        var ancestor = url
        var missing: [String] = []
        while !FileManager.default.fileExists(atPath: ancestor.path) && ancestor.path != "/" {
            missing.append(ancestor.lastPathComponent)
            ancestor.deleteLastPathComponent()
        }
        guard let buffer = realpath(ancestor.path, nil) else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .ENOENT)
        }
        defer { free(buffer) }
        return missing.reversed().reduce(URL(fileURLWithPath: String(cString: buffer))) {
            $0.appendingPathComponent($1)
        }
    }

    private static func localDestination(old: URL, oldName: String, newName: String) -> URL {
        let replaced = old.path.replacingOccurrences(of: "/" + oldName, with: "/" + newName)
            .replacingOccurrences(of: oldName + "/", with: newName + "/")
        if replaced != old.path { return URL(fileURLWithPath: replaced).standardizedFileURL }
        return old.deletingLastPathComponent().appendingPathComponent(newName)
    }

    private static func isWithin(_ child: URL, _ parent: URL) -> Bool {
        child.path == parent.path || child.path.hasPrefix(parent.path + "/")
    }

    private static func displayedPath(_ url: URL, relativeTo root: URL, like original: String) -> String {
        if original.hasPrefix("/") { return url.path }
        let from = root.pathComponents
        let to = url.pathComponents
        let common = zip(from, to).prefix(while: { $0 == $1 }).count
        let relative = (Array(repeating: "..", count: from.count - common) + to.dropFirst(common)).joined(separator: "/")
        return original.hasPrefix("./") && !relative.hasPrefix("..") ? "./" + relative : relative
    }

    private static func validateDestinationParents(_ destination: URL, excluding source: URL) throws {
        var parent = destination.deletingLastPathComponent()
        while parent.path != "/" {
            if FileManager.default.fileExists(atPath: parent.path) {
                let values = try parent.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory == true, values.isSymbolicLink != true, !isWithin(parent, source) else {
                    throw RenameError.invalid("Pod 目标父路径无效：\(parent.path)")
                }
                break
            }
            parent.deleteLastPathComponent()
        }
    }

    private static func createParents(_ directory: URL, created: inout [URL]) throws {
        guard !FileManager.default.fileExists(atPath: directory.path) else { return }
        try createParents(directory.deletingLastPathComponent(), created: &created)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        created.append(directory)
    }

    private static func entries(in directory: URL) throws -> (files: [URL], directories: [URL]) {
        var files: [URL] = []
        var directories: [URL] = []
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)).sorted(by: { $0.path < $1.path }) {
            let values = try url.resourceValues(forKeys: keys)
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true {
                if ignoredDirectories.contains(url.lastPathComponent) || ignoredSuffixes.contains(where: url.lastPathComponent.hasSuffix) { continue }
                directories.append(url)
                let children = try entries(in: url)
                directories += children.directories
                files += children.files
            } else if values.isRegularFile == true { files.append(url) }
        }
        return (files, directories)
    }

    private static func replacing(_ text: String, pattern: String, transform: (NSTextCheckingResult, String) -> String) throws -> String {
        let regex = try NSRegularExpression(pattern: pattern)
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            if let range = Range(match.range, in: result) { result.replaceSubrange(range, with: transform(match, text)) }
        }
        return result
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, _ text: String) -> String {
        guard let range = Range(match.range(at: index), in: text) else { return "" }
        return String(text[range])
    }

    private static func renamedPath(_ path: String, mapping: [String: String]) -> String {
        path.components(separatedBy: "/").map { part in
            if let name = mapping[part] { return name }
            let file = part as NSString
            for (old, new) in mapping where part == old + "-Swift.h" { return new + "-Swift.h" }
            if sourceExtensions.contains(file.pathExtension) || file.pathExtension == "podspec" {
                return replacingBasename(file.deletingPathExtension, mapping: mapping) + "." + file.pathExtension
            }
            return part
        }.joined(separator: "/")
    }

    private static func replacingBasename(_ basename: String, mapping: [String: String]) -> String {
        // Every fragment is escaped, so the alternation cannot be invalid.
        let keys = mapping.keys.sorted { $0.count == $1.count ? $0 < $1 : $0.count > $1.count }
        let regex = try! NSRegularExpression(pattern: keys.map(NSRegularExpression.escapedPattern).joined(separator: "|"))
        var result = basename
        for match in regex.matches(in: basename, range: NSRange(basename.startIndex..., in: basename)).reversed() {
            if let original = Range(match.range, in: basename), let range = Range(match.range, in: result),
               let replacement = mapping[String(basename[original])] {
                result.replaceSubrange(range, with: replacement)
            }
        }
        return result
    }

    private static func replaceReferences(_ text: String, extension ext: String, mapping: [String: String]) throws -> String {
        var result = try replacing(text, pattern: #"(\bimport\s+|@import\s+)([A-Za-z_][A-Za-z0-9_]*)"#) { match, input in
            group(match, 1, input) + (mapping[group(match, 2, input)] ?? group(match, 2, input))
        }
        result = try replacing(result, pattern: #"(#\s*(?:import|include)\s*[<"])([^>"\r\n]+)([>"])"#) { match, input in
            group(match, 1, input) + renamedPath(group(match, 2, input), mapping: mapping) + group(match, 3, input)
        }
        result = try replacing(result, pattern: #"(\b(?:MDPBindSwiftService|MDPBindGoto)\s*\([^,\n]+,[^,\n]+,\s*)([A-Za-z_][A-Za-z0-9_]*)(\s*\))"#) { match, input in
            group(match, 1, input) + (mapping[group(match, 2, input)] ?? group(match, 2, input)) + group(match, 3, input)
        }
        if ext == "podspec" {
            result = try replacing(result, pattern: #"(\b(?:\w+\.name\s*=\s*|dependency\s+)["'])([^"']+)(["'])"#) { match, input in
                group(match, 1, input) + renamedPath(group(match, 2, input), mapping: mapping) + group(match, 3, input)
            }
            result = try replacing(result, pattern: #"(["'])([^"'\r\n]*)(["'])"#) { match, input in
                group(match, 1, input) + renamedPath(group(match, 2, input), mapping: mapping) + group(match, 3, input)
            }
        }
        if ext == "pbxproj" || ext == "xcconfig" {
            result = try replacing(result, pattern: #"[^\s;"'=()<>]+"#) { match, input in
                renamedPath(group(match, 0, input), mapping: mapping)
            }
        }
        return result
    }

    private static func replacePodfile(_ text: String, mapping: [String: String], paths: [String: String]) throws -> String {
        try text.components(separatedBy: "\n").map { line in
            var quote: Character?
            var escaped = false
            var comment = line.endIndex
            for index in line.indices {
                let char = line[index]
                if escaped { escaped = false; continue }
                if char == "\\" { escaped = true; continue }
                if let active = quote {
                    if char == active { quote = nil }
                } else if char == "\"" || char == "'" { quote = char }
                else if char == "#" { comment = index; break }
            }
            var code = String(line[..<comment])
            code = try replacing(code, pattern: #"(\b(?:pod|pod_local)\s*["'])([^"']+)(["'])"#) { match, input in
                let name = group(match, 2, input)
                return group(match, 1, input) + (mapping[name] ?? name) + group(match, 3, input)
            }
            code = try replacing(code, pattern: #"((?::path\s*=>|\bpath:)\s*["'])([^"']+)(["'])"#) { match, input in
                let path = group(match, 2, input)
                return group(match, 1, input) + (paths[path] ?? path) + group(match, 3, input)
            }
            return code + line[comment...]
        }.joined(separator: "\n")
    }
}
