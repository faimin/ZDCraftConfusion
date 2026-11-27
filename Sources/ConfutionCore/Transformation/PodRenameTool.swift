import Foundation

public struct PodRenameApproval: Identifiable, Sendable {
    public let id: UUID
    public let root: URL
    public let localPath: String
    public let oldName: String
    public let newName: String
    public let previews: [ChangePreview]
}

/// Static literal-only local Pod logical/module rename. Does not execute Ruby,
/// install Pods, rename directories or touch remote dependencies.
public actor PodRenameTool {
    private let store: ChangeStore
    private let preview: @Sendable (ChangeSet) async throws -> [ChangePreview]
    private struct Pending { let approval: PodRenameApproval; let changes: ChangeSet; let device: UInt64; let inode: UInt64; let revision: UUID }
    private var pending: Pending?
    private var inFlight = false
    private var revision = UUID()
    public init(store: ChangeStore) {
        self.store = store
        preview = { try await store.preview($0, maxFileBytes: 1_048_576, maxTotalBytes: 16 * 1_048_576) }
    }
    init(store: ChangeStore, preview: @escaping @Sendable (ChangeSet) async throws -> [ChangePreview]) {
        self.store = store
        self.preview = preview
    }

    public func prepare(root: URL, oldName: String, newName: String) async throws -> PodRenameApproval {
        guard !inFlight else { throw SwiftSymbolError.unsupported }
        inFlight = true; pending = nil
        revision = UUID()
        let operation = revision
        defer { inFlight = false }
        try Task.checkCancellation()
        guard valid(oldName), valid(newName), oldName != newName else { throw SwiftSymbolError.invalidMapping }
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        let attributes = try FileManager.default.attributesOfItem(atPath: root.path)
        guard let device = attributes[.systemNumber] as? NSNumber, let inode = attributes[.systemFileNumber] as? NSNumber else { throw SwiftSymbolError.unsupported }
        let podfile = try read(root, "Podfile")
        guard let text = String(data: podfile, encoding: .utf8), !text.contains(newName) else { throw SwiftSymbolError.invalidMapping }
        let lines = text.components(separatedBy: "\n")
        var localPath: String?, foundLine: String?
        var targetDepth = 0
        for line in lines {
            let value = line.trimmingCharacters(in: .whitespaces)
            if value.isEmpty || value.hasPrefix("#") { continue }
            if value.hasPrefix("pod ") {
                guard let parts = literalPod(value) else { throw SwiftSymbolError.unsupported }
                if parts.0 == oldName {
                    guard localPath == nil, let path = parts.1 else { throw SwiftSymbolError.unsupported }
                    localPath = path; foundLine = line
                }
            } else {
                // Restricted static DSL: no calls/interpolation/hooks/variables.
                guard value == "end" || literal(value, prefix: "target ", suffix: " do") != nil ||
                      value.range(of: "^platform :[a-z]+, '[0-9.]+'$", options: .regularExpression) != nil else { throw SwiftSymbolError.unsupported }
                if value == "end" { guard targetDepth > 0 else { throw SwiftSymbolError.unsupported }; targetDepth -= 1 }
                if value.hasPrefix("target ") { targetDepth += 1 }
            }
        }
        guard targetDepth == 0 else { throw SwiftSymbolError.unsupported }
        guard let path = localPath, let originalLine = foundLine, safe(path) else { throw SwiftSymbolError.unsupported }
        let specPath = path + "/" + oldName + ".podspec"
        let specData = try read(root, specPath)
        guard let spec = String(data: specData, encoding: .utf8), !spec.contains(newName) else { throw SwiftSymbolError.invalidMapping }
        var nameLine: String?
        var specState = 0
        var properties: Set<String> = []
        for line in spec.components(separatedBy: "\n") {
            let value = line.trimmingCharacters(in: .whitespaces)
            if value.isEmpty || value.hasPrefix("#") { continue }
            if value == "Pod::Spec.new do |s|" { guard specState == 0 else { throw SwiftSymbolError.unsupported }; specState = 1; continue }
            if value == "end" { guard specState == 1 else { throw SwiftSymbolError.unsupported }; specState = 2; continue }
            guard specState == 1 else { throw SwiftSymbolError.unsupported }
            guard value.range(of: "^s\\.[a-z_]+ = '[A-Za-z0-9_./*{},: -]+'$", options: .regularExpression) != nil else { throw SwiftSymbolError.unsupported }
            let property = String(value.split(separator: " ")[0].dropFirst(2))
            guard ["name", "version", "source_files", "summary", "description", "homepage", "license", "swift_version", "platform"].contains(property),
                  properties.insert(property).inserted else { throw SwiftSymbolError.unsupported }
            if value == "s.name = '\(oldName)'" { guard nameLine == nil else { throw SwiftSymbolError.unsupported }; nameLine = line }
            else if value.contains(oldName) { throw SwiftSymbolError.ambiguousReference }
        }
        guard specState == 2, let nameLine else { throw SwiftSymbolError.unsupported }
        let changedPodfile = text.replacingOccurrences(of: originalLine, with: originalLine.replacingOccurrences(of: "pod '\(oldName)'", with: "pod '\(newName)'"))
        let changedSpec = spec.replacingOccurrences(of: nameLine, with: nameLine.replacingOccurrences(of: "'\(oldName)'", with: "'\(newName)'"))
        var replacements: [FileReplacement] = [
            .init(relativePath: "Podfile", expectedOriginalSHA256: FileDigest.sha256(podfile), replacement: Data(changedPodfile.utf8)),
            .init(relativePath: specPath, expectedOriginalSHA256: FileDigest.sha256(specData), replacement: Data(changedSpec.utf8))
        ]
        var options = ScanOptions(); options.maxFiles = 1000; options.maxFileBytes = 1_048_576
        options.extensions = ["swift", "m", "mm", "h", "pch", "xib", "storyboard", "pbxproj", "xcconfig", "modulemap", "plist", "podspec", "json", "yaml", "yml", "lock"]
        let snapshot = try await ProjectScanner().scan(root: root, options: options)
        guard snapshot.skippedPaths.allSatisfy({ options.excludedDirectoryNames.contains(URL(fileURLWithPath: $0).lastPathComponent) }) else { throw SwiftSymbolError.unsupported }
        var total = podfile.count + specData.count
        for file in snapshot.files {
            if file.relativePath == specPath { continue }
            try Task.checkCancellation()
            let data = try read(root, file.relativePath)
            guard data.count <= 8 * 1_048_576 - total, let source = String(data: data, encoding: .utf8) else { throw CandidateError.outputLimit }
            total += data.count
            guard !source.contains(newName) else { throw SwiftSymbolError.invalidMapping }
            var changed = source
            if file.relativePath.hasSuffix(".swift") {
                changed = source.components(separatedBy: "\n").map { line in
                    line.trimmingCharacters(in: .whitespaces) == "import \(oldName)" ? line.replacingOccurrences(of: "import \(oldName)", with: "import \(newName)") : line
                }.joined(separator: "\n")
            } else if ["h", "m", "mm", "pch"].contains(URL(fileURLWithPath: file.relativePath).pathExtension) {
                changed = source.replacingOccurrences(of: "#import <\(oldName)/", with: "#import <\(newName)/")
                    .replacingOccurrences(of: "@import \(oldName);", with: "@import \(newName);")
            }
            // Any other occurrence, including bindings/interface files, is a review blocker.
            guard !changed.contains(oldName) else { throw SwiftSymbolError.ambiguousReference }
            if changed != source { replacements.append(.init(relativePath: file.relativePath, expectedOriginalSHA256: FileDigest.sha256(data), replacement: Data(changed.utf8))) }
        }
        let changes = ChangeSet(projectRoot: root, replacements: replacements)
        let previews = try await preview(changes)
        try Task.checkCancellation()
        guard revision == operation else { throw SwiftSymbolError.invalidMapping }
        let approval = PodRenameApproval(id: UUID(), root: root, localPath: path, oldName: oldName, newName: newName, previews: previews)
        pending = .init(approval: approval, changes: changes, device: device.uint64Value, inode: inode.uint64Value, revision: operation)
        return approval
    }

    public func confirm(id: UUID) async throws -> UUID {
        try Task.checkCancellation()
        guard !inFlight, let item = pending, item.approval.id == id else { throw SwiftSymbolError.invalidMapping }
        pending = nil
        // Repeat bounded analysis: a new/changed previously untouched reference
        // must invalidate the reviewed replacement set before any write.
        let fresh = try await prepare(root: item.approval.root, oldName: item.approval.oldName, newName: item.approval.newName)
        try Task.checkCancellation()
        guard pending?.approval.id == fresh.id, pending?.revision == revision,
              fresh.previews.count == item.approval.previews.count,
              zip(fresh.previews, item.approval.previews).allSatisfy({ $0.relativePath == $1.relativePath && $0.original == $1.original && $0.replacement == $1.replacement }) else {
            pending = nil; throw SwiftSymbolError.invalidMapping
        }
        pending = nil; inFlight = true
        defer { inFlight = false }
        return try await store.apply(item.changes, expectedRoot: (item.device, item.inode), maxFileBytes: 1_048_576)
    }
    /// Invalidates suspended preflight as well as an already published approval.
    public func discard(id: UUID) {
        revision = UUID()
        if pending?.approval.id == id { pending = nil }
    }
    private func read(_ root: URL, _ path: String) throws -> Data {
        try StegoResourceLoader.readRegularFile(from: ChangeValidator.file(root: root, relativePath: path), maxBytes: 1_048_576)
    }
    private func valid(_ text: String) -> Bool {
        text.utf8.count <= 100 && text.range(of: "^[A-Za-z][A-Za-z0-9_]*$", options: .regularExpression) != nil
    }
    private func safe(_ path: String) -> Bool {
        !path.hasPrefix("/") && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
    private func literal(_ value: String, prefix: String, suffix: String) -> String? {
        guard value.hasPrefix(prefix + "'"), value.hasSuffix("'" + suffix) else { return nil }
        let body = String(value.dropFirst(prefix.count + 1).dropLast(suffix.count + 1))
        return body.range(of: "^[A-Za-z0-9_./~> -]+$", options: .regularExpression) != nil ? body : nil
    }
    private func literalPod(_ line: String) -> (String, String?)? {
        let parts = line.components(separatedBy: ", ")
        guard let name = literal(parts[0], prefix: "pod ", suffix: ""), valid(name), parts.count <= 2 else { return nil }
        if parts.count == 1 { return (name, nil) }
        if let path = literal(parts[1], prefix: ":path => ", suffix: "") { return (name, path) }
        if literal(parts[1], prefix: "", suffix: "") != nil { return (name, nil) }
        return nil
    }
}
