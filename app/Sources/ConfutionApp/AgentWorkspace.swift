import Foundation

/// Local agents are an extension to the original API-only pipeline. Give them
/// a disposable source copy so the same postprocessing gates every candidate.
struct AgentWorkspace: Sendable {
    let directory: URL
    let source: URL
    private let initialCode: String

    init(file: SourceFileRef, code: String) throws {
        initialCode = code
        let components = file.relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard !file.relativePath.hasPrefix("/"), !components.isEmpty,
              components.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }) else {
            throw APIClientError.other("智能体临时文件路径无效")
        }
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("refactor-agent-\(UUID())", isDirectory: true)
        source = directory.appendingPathComponent(file.relativePath)
        do {
            try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
            try code.write(to: source, atomically: true, encoding: .utf8)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    func readCandidate() throws -> String {
        let resolved = source.standardizedFileURL.resolvingSymlinksInPath()
        let root = directory.standardizedFileURL.resolvingSymlinksInPath()
        guard resolved.path.hasPrefix(root.path + "/") else {
            throw APIClientError.other("智能体输出路径越过临时目录")
        }
        return try String(contentsOf: resolved, encoding: .utf8)
    }

    /// Assistant messages are not arbitrary source. Require one complete
    /// fenced response; diagnostic prose and partial tool patches are rejected.
    func candidate(response: String, allowUnchangedFile: Bool = false) throws -> String {
        let trimmed = response.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("```"), trimmed.hasSuffix("\n```"), let firstLine = trimmed.firstIndex(of: "\n") {
            let language = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 3)..<firstLine]
                .trimmingCharacters(in: .whitespaces).lowercased()
            if ["", "swift", "objective-c", "objc", "c", "cpp", "objectivec", "dart"].contains(language) {
                let start = trimmed.index(after: firstLine)
                let end = trimmed.index(trimmed.endIndex, offsetBy: -4)
                if start <= end {
                    let source = String(trimmed[start..<end])
                    let outsideLiterals = SourceChunker.maskLiteralsAndComments(source)
                    if !outsideLiterals.components(separatedBy: .newlines).contains("```"),
                       !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return source }
                }
            }
        }
        // Compatibility with agents whose native contract is file editing.
        let staged = try readCandidate()
        guard isChanged(staged) || (allowUnchangedFile && !staged.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) else {
            throw APIClientError.other("智能体未返回有效修改，临时源码未改变；请查看工具错误后重试，未生成候选")
        }
        return staged
    }

    private func isChanged(_ code: String) -> Bool {
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines)
        return !normalized.isEmpty && normalized != initialCode.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}
