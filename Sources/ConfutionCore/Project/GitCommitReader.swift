import Foundation

public struct GitCommitBlob: Sendable {
    public let commitID: String
    public let relativePath: String
    public let objectID: String
    public let data: Data
}

/// Historical object access only; never checkout, filter conversion or fetch.
public actor GitCommitReader {
    public init() {}

    /// Fixed-tree attributes plus repository-local info/attributes overrides.
    /// Reports metadata only; never executes conversion drivers.
    public func attributes(root: URL, commitID: String, relativePath: String) async throws -> GitIndexAttributes {
        try Task.checkCancellation()
        guard validID(commitID), !relativePath.isEmpty, !relativePath.hasPrefix("/"),
              !relativePath.contains("\0"), relativePath.utf8.count <= 4096,
              relativePath.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw GitStatusError.malformed }
        let output = try await run(["-c", "core.attributesFile=/dev/null", "check-attr", "--source=\(commitID)", "-z", "filter", "working-tree-encoding", "eol", "--", relativePath], root: root, limit: 32_768)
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

    public func resolve(root: URL, revision: String) async throws -> String {
        guard !revision.isEmpty, revision.utf8.count <= 1024, !revision.hasPrefix("-"), !revision.contains("\0"), !revision.contains("\n") else {
            throw GitStatusError.malformed
        }
        let output = try await run(["rev-parse", "--verify", "--end-of-options", revision + "^{commit}"], root: root, limit: 128)
        guard let text = String(data: output, encoding: .utf8), text.hasSuffix("\n") else { throw GitStatusError.malformed }
        let id = String(text.dropLast())
        guard validID(id) else { throw GitStatusError.malformed }
        return id
    }

    public func read(root: URL, commitID: String, relativePath: String, maxBytes: Int = 1_048_576) async throws -> GitCommitBlob {
        try Task.checkCancellation()
        guard validID(commitID), !relativePath.isEmpty, relativePath.utf8.count <= 4096, !relativePath.contains("\0"),
              !relativePath.hasPrefix("/"), relativePath.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              maxBytes > 0, maxBytes <= 16_777_216 else { throw GitStatusError.malformed }
        let prefixData = try await run(["rev-parse", "--show-prefix"], root: root, limit: 8192)
        guard prefixData.last == 10, let prefix = String(data: prefixData.dropLast(), encoding: .utf8) else { throw GitStatusError.malformed }
        let fullPath = prefix + relativePath
        let records = try await run(["ls-tree", "-z", "--full-tree", commitID, "--", fullPath], root: root, limit: 16_384)
        let items = records.split(separator: 0, omittingEmptySubsequences: false)
        guard items.count == 2, items.last?.isEmpty == true, let record = items.first, let tab = record.firstIndex(of: 9),
              String(data: record[record.index(after: tab)...], encoding: .utf8) == fullPath,
              let header = String(data: record[..<tab], encoding: .utf8) else { throw GitStatusError.malformed }
        let fields = header.split(separator: " ", omittingEmptySubsequences: false)
        guard fields.count == 3, ["100644", "100755"].contains(fields[0]), fields[1] == "blob", validID(String(fields[2])) else { throw GitStatusError.malformed }
        let objectID = String(fields[2])
        let sizeData = try await run(["cat-file", "-s", objectID], root: root, limit: 128)
        guard let value = String(data: sizeData, encoding: .utf8), let size = Int(value.trimmingCharacters(in: .newlines)), size >= 0 else { throw GitStatusError.malformed }
        guard size <= maxBytes else { throw GitStatusError.limitExceeded }
        let data = try await run(["cat-file", "blob", objectID], root: root, limit: maxBytes)
        guard data.count == size else { throw GitStatusError.malformed }
        return GitCommitBlob(commitID: commitID, relativePath: relativePath, objectID: objectID, data: data)
    }

    private func validID(_ id: String) -> Bool {
        [40, 64].contains(id.count) && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    public func changes(root: URL, baseCommitID: String, targetCommitID: String) async throws -> [GitBaselineEntry] {
        try Task.checkCancellation()
        guard validID(baseCommitID), validID(targetCommitID) else { throw GitStatusError.malformed }
        // --relative excludes paths outside a nested project. --no-renames
        // avoids similarity content reads; raw object IDs pin both versions.
        let output = try await run(["diff-tree", "--no-commit-id", "--raw", "-r", "-z", "--no-renames", "--no-ext-diff", "--no-textconv", "--no-abbrev", "--relative",
            baseCommitID, targetCommitID, "--", "."], root: root, limit: 16_777_216)
        return try GitBaselineDiff.parse(output)
    }

    public func difference(root: URL, baseCommitID: String, targetCommitID: String, relativePath: String) async throws -> SourceTextDiffResult {
        let entries = try await changes(root: root, baseCommitID: baseCommitID, targetCommitID: targetCommitID)
        guard let entry = entries.first(where: { $0.path == relativePath }) else { throw GitStatusError.malformed }
        let supported = ["000000", "100644", "100755"]
        guard supported.contains(entry.originalMode), supported.contains(entry.targetMode) else { throw GitStatusError.malformed }
        let original: Data
        if entry.originalMode == "000000" { original = Data() }
        else {
            let blob = try await read(root: root, commitID: baseCommitID, relativePath: relativePath)
            guard blob.objectID == entry.originalObjectID else { throw GitStatusError.malformed }
            original = blob.data
        }
        let target: Data
        if entry.targetMode == "000000" { target = Data() }
        else {
            let blob = try await read(root: root, commitID: targetCommitID, relativePath: relativePath)
            guard blob.objectID == entry.targetObjectID else { throw GitStatusError.malformed }
            target = blob.data
        }
        return try SourceTextDiff.render(original: original, target: target)
    }

    /// Sequential, bounded inspection; retains metadata only, never source bytes.
    /// Binary means NUL-containing or non-UTF8, not a MIME-type assertion.
    public func report(root: URL, baseCommitID: String, targetCommitID: String,
                       maxBlobBytes: Int = 1_048_576, maxEntries: Int = 200,
                       maxTotalReadBytes: Int = 33_554_432) async throws -> GitBaselineReport {
        try Task.checkCancellation()
        guard maxBlobBytes > 0, maxBlobBytes <= 1_048_576, maxEntries > 0, maxEntries <= 20_000,
              maxTotalReadBytes > 0, maxTotalReadBytes <= 33_554_432 else { throw GitStatusError.limitExceeded }
        let entries = try await changes(root: root, baseCommitID: baseCommitID, targetCommitID: targetCommitID)
        guard entries.count <= maxEntries else { throw GitStatusError.limitExceeded }
        var items: [GitBaselineReportItem] = []
        var remaining = maxTotalReadBytes
        for entry in entries {
            try Task.checkCancellation()
            var classification: GitBlobClassification = .text
            for (mode, commit, objectID) in [(entry.originalMode, baseCommitID, entry.originalObjectID),
                                            (entry.targetMode, targetCommitID, entry.targetObjectID)] {
                if mode == "000000" { continue }
                guard ["100644", "100755"].contains(mode) else { classification = .unsupported; break }
                // Reserve a worst-case read budget before each process query.
                guard remaining >= maxBlobBytes else { throw GitStatusError.limitExceeded }
                remaining -= maxBlobBytes
                do {
                    let blob = try await read(root: root, commitID: commit, relativePath: entry.path, maxBytes: maxBlobBytes)
                    remaining += maxBlobBytes - blob.data.count
                    guard blob.objectID == objectID else { throw GitStatusError.malformed }
                    if blob.data.contains(0) || String(data: blob.data, encoding: .utf8) == nil { classification = .binary }
                    if GitLFSPointer.inspect(blob.data) != .notPointer { classification = .lfsPointer; break }
                } catch is CancellationError { throw CancellationError() }
                catch GitStatusError.limitExceeded { classification = .oversized; break }
                catch { classification = .unavailable; break }
            }
            items.append(.init(entry: entry, classification: classification))
        }
        try Task.checkCancellation()
        return GitBaselineReport(baseCommitID: baseCommitID, targetCommitID: targetCommitID, items: items)
    }

    private func run(_ arguments: [String], root: URL, limit: Int) async throws -> Data {
        do {
            let result = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/git"),
                arguments: ["--no-optional-locks", "--no-lazy-fetch", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null"] + arguments,
                directory: root, environment: ["PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
                    "GIT_ALLOW_PROTOCOL": "", "GIT_NO_LAZY_FETCH": "1", "GIT_NO_REPLACE_OBJECTS": "1", "GIT_LITERAL_PATHSPECS": "1", "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0"],
                maxOutputBytes: limit, timeout: .seconds(15))
            guard result.exitCode == 0 else { throw GitReadError.commandFailed }
            return result.output
        } catch OwnedProcessError.outputLimit { throw GitStatusError.limitExceeded }
        catch OwnedProcessError.timedOut { throw GitReadError.timedOut }
    }
}
