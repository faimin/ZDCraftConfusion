import Foundation

public struct GitIndexBlob: Sendable {
    public let relativePath: String
    public let objectID: String
    public let data: Data
}

public struct GitIndexAttributes: Sendable, Equatable {
    public let filter: String
    public let workingTreeEncoding: String
    public let endOfLine: String
    public var requiresConversionReview: Bool {
        [filter, workingTreeEncoding, endOfLine].contains { !["unspecified", "unset"].contains($0) }
    }
}

/// Reads a stage-zero blob, not working-tree bytes. No filters, textconv,
/// smudge, checkout, remote fetch or index mutation. Not a changed-path query.
public actor GitIndexReader {
    public init() {}

    /// Index .gitattributes plus Git's repository-local attribute overrides.
    /// Reports conversion metadata only; never invokes a filter driver.
    public func attributes(projectRoot: URL, relativePath: String) async throws -> GitIndexAttributes {
        try Task.checkCancellation()
        guard !relativePath.hasPrefix("/"), !relativePath.contains("\0"), relativePath.utf8.count <= 4096,
              relativePath.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw GitStatusError.malformed }
        let output = try await run(["-c", "core.attributesFile=/dev/null", "check-attr", "--cached", "-z", "filter", "working-tree-encoding", "eol", "--", relativePath],
            root: projectRoot.standardizedFileURL.resolvingSymlinksInPath(), limit: 32_768)
        let fields = output.split(separator: 0, omittingEmptySubsequences: false)
        guard fields.count == 10, fields.last?.isEmpty == true else { throw GitStatusError.malformed }
        var values: [String: String] = [:]
        for offset in stride(from: 0, to: 9, by: 3) {
            guard String(data: fields[offset], encoding: .utf8) == relativePath,
                  let attribute = String(data: fields[offset + 1], encoding: .utf8),
                  ["filter", "working-tree-encoding", "eol"].contains(attribute), values[attribute] == nil,
                  let value = String(data: fields[offset + 2], encoding: .utf8), !value.isEmpty else { throw GitStatusError.malformed }
            values[attribute] = value
        }
        guard let filter = values["filter"], let encoding = values["working-tree-encoding"], let eol = values["eol"] else { throw GitStatusError.malformed }
        return .init(filter: filter, workingTreeEncoding: encoding, endOfLine: eol)
    }

    public func read(projectRoot: URL, relativePath: String, maxBytes: Int = 1_048_576) async throws -> GitIndexBlob {
        try Task.checkCancellation()
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard !relativePath.isEmpty, relativePath.utf8.count <= 4096, !relativePath.contains("\0"),
              !relativePath.hasPrefix("/"), components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              maxBytes > 0, maxBytes <= 16_777_216 else { throw GitStatusError.malformed }
        let root = projectRoot.standardizedFileURL.resolvingSymlinksInPath()
        // --full-name gives repository-relative filenames even from a nested cwd.
        let prefixData = try await run(["rev-parse", "--show-prefix"], root: root, limit: 8192)
        guard prefixData.last == 10, let prefix = String(data: prefixData.dropLast(), encoding: .utf8) else { throw GitStatusError.malformed }
        let expectedPath = prefix + relativePath
        let records = try await run(["ls-files", "--stage", "--full-name", "-z", "--", relativePath], root: root, limit: 16_384)
        let items = records.split(separator: 0, omittingEmptySubsequences: false)
        guard items.count == 2, items.last?.isEmpty == true, let record = items.first,
              let tab = record.firstIndex(of: 9), let header = String(data: record[..<tab], encoding: .utf8),
              let path = String(data: record[record.index(after: tab)...], encoding: .utf8), path == expectedPath else {
            throw GitStatusError.malformed
        }
        let fields = header.split(separator: " ", omittingEmptySubsequences: false)
        guard fields.count == 3, ["100644", "100755"].contains(fields[0]), fields[2] == "0",
              [40, 64].contains(fields[1].count), fields[1].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw GitStatusError.malformed
        }
        let objectID = String(fields[1])
        // Size check prevents needlessly decompressing a huge object into stdout.
        let sizeData = try await run(["cat-file", "-s", objectID], root: root, limit: 128)
        guard let sizeString = String(data: sizeData, encoding: .utf8), let size = Int(sizeString.trimmingCharacters(in: .newlines)), size >= 0 else {
            throw GitStatusError.malformed
        }
        guard size <= maxBytes else { throw GitStatusError.limitExceeded }
        let data = try await run(["cat-file", "blob", objectID], root: root, limit: maxBytes)
        guard data.count == size else { throw GitStatusError.malformed }
        return GitIndexBlob(relativePath: relativePath, objectID: objectID, data: data)
    }

    private func run(_ arguments: [String], root: URL, limit: Int) async throws -> Data {
        do {
            let result = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/git"),
                arguments: ["--no-optional-locks", "--no-lazy-fetch", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "protocol.allow=never"] + arguments,
                directory: root,
                environment: ["PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_OPTIONAL_LOCKS": "0",
                    "GIT_ALLOW_PROTOCOL": "", "GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1", "GIT_NO_REPLACE_OBJECTS": "1", "GIT_LITERAL_PATHSPECS": "1", "LC_ALL": "C"],
                maxOutputBytes: limit, timeout: .seconds(15))
            guard result.exitCode == 0 else { throw GitReadError.commandFailed }
            return result.output
        } catch OwnedProcessError.outputLimit { throw GitStatusError.limitExceeded }
        catch OwnedProcessError.timedOut { throw GitReadError.timedOut }
    }
}
