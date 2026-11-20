import Foundation

public struct GitProjectStatus: Sendable {
    public let projectRoot: URL
    public let entries: [GitStatusEntry]
}

public enum GitReadError: Error, Sendable { case unavailable, commandFailed, timedOut, busy, unsafeConfiguration }

/// Read-only porcelain status. No shell, network, fsmonitor hook or index refresh.
public actor GitStatusReader {
    private var running = false
    private let executable: URL
    private let maxOutputBytes: Int
    private let timeout: Duration
    public init() {
        executable = URL(fileURLWithPath: "/usr/bin/git")
        maxOutputBytes = 16_777_216
        timeout = .seconds(15)
    }
    init(executable: URL, maxOutputBytes: Int = 16_777_216, timeout: Duration = .seconds(15)) {
        self.executable = executable
        self.maxOutputBytes = maxOutputBytes
        self.timeout = timeout
    }

    public func status(projectRoot: URL) async throws -> GitProjectStatus {
        try Task.checkCancellation()
        guard !running else { throw GitReadError.busy }
        running = true
        defer { running = false }
        let root = projectRoot.standardizedFileURL.resolvingSymlinksInPath()
        // Fail closed rather than run status in repositories whose conversion
        // drivers may execute arbitrary commands. Configuration reads do not
        // perform content conversion. No silent override of required filters.
        let config = try await run(["config", "--null", "--list", "--includes"], root: root)
        for record in config.split(separator: 0) {
            let key = record.prefix(while: { $0 != 10 })
            guard let name = String(data: key, encoding: .utf8) else { throw GitReadError.unsafeConfiguration }
            if name.lowercased().hasPrefix("filter.") { throw GitReadError.unsafeConfiguration }
        }
        // show-prefix is root-relative; remove exactly the command's trailing LF,
        // not arbitrary whitespace (a directory may itself contain newlines).
        let prefixData = try await run(["rev-parse", "--show-prefix"], root: root)
        guard prefixData.last == 10, let prefix = String(data: prefixData.dropLast(), encoding: .utf8) else { throw GitStatusError.malformed }
        let data = try await run(["status", "--porcelain=v1", "-z", "--untracked-files=all", "--ignore-submodules=all", "--", "."], root: root)
        let entries = try GitStatusParser.parsePorcelainV1(data).compactMap { entry -> GitStatusEntry? in
            guard entry.path.hasPrefix(prefix) else { return nil }
            let path = String(entry.path.dropFirst(prefix.count))
            guard !path.isEmpty else { return nil }
            let original = entry.originalPath.flatMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil }
            return GitStatusEntry(indexStatus: entry.indexStatus, worktreeStatus: entry.worktreeStatus, path: path, originalPath: original)
        }
        return GitProjectStatus(projectRoot: root, entries: entries)
    }

    private func run(_ arguments: [String], root: URL) async throws -> Data {
        do {
            let result = try await OwnedProcessRunner.run(executable: executable,
                arguments: ["--no-optional-locks", "--no-lazy-fetch", "-c", "core.fsmonitor=false", "-c", "core.untrackedCache=false", "-c", "core.hooksPath=/dev/null"] + arguments,
                directory: root,
                environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "GIT_OPTIONAL_LOCKS": "0", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": "", "GIT_NO_REPLACE_OBJECTS": "1", "LC_ALL": "C"],
                maxOutputBytes: maxOutputBytes, timeout: timeout)
            guard result.exitCode == 0 else { throw GitReadError.commandFailed }
            return result.output
        } catch OwnedProcessError.outputLimit { throw GitStatusError.limitExceeded }
        catch OwnedProcessError.timedOut { throw GitReadError.timedOut }
        catch OwnedProcessError.unavailable { throw GitReadError.unavailable }
    }
}
