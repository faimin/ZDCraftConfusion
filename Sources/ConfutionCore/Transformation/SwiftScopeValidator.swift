import Foundation

/// Verification evidence only; never an application authorization or project build.
public struct SwiftScopeValidationResult: Sendable {
    public struct File: Sendable {
        public let relativePath: String
        public let originalSHA256: String
        public let effectiveSHA256: String
    }
    public let status: SyntaxValidationStatus
    public let files: [File]
    public let rootDevice: UInt64
    public let rootInode: UInt64
}

/// One independent standard-library module. No project configuration, imports,
/// macros, plugins, scripts, generated sources or program execution.
public actor SwiftScopeValidator {
    private let executable: URL
    private let timeout: Duration
    private let maxTotalBytes: Int

    public init() {
        executable = URL(fileURLWithPath: "/usr/bin/xcrun")
        timeout = .seconds(60)
        maxTotalBytes = 16 * 1_048_576
    }

    init(executable: URL = URL(fileURLWithPath: "/usr/bin/xcrun"), timeout: Duration = .seconds(60), maxTotalBytes: Int = 16 * 1_048_576) {
        self.executable = executable; self.timeout = timeout; self.maxTotalBytes = maxTotalBytes
    }

    public func validate(snapshot: ProjectSnapshot, candidates: [RefactorCandidate]) async throws -> SwiftScopeValidationResult {
        try await SyntaxProcessPermit.shared.acquire()
        do {
            let result = try await perform(snapshot: snapshot, candidates: candidates)
            await SyntaxProcessPermit.shared.release()
            return result
        } catch {
            await SyntaxProcessPermit.shared.release()
            throw error
        }
    }

    private func identity(_ root: URL) throws -> (UInt64, UInt64) {
        guard root.standardizedFileURL.resolvingSymlinksInPath() == root else { throw ChangeError.invalidPath(root.path) }
        let values = try FileManager.default.attributesOfItem(atPath: root.path)
        guard values[.type] as? FileAttributeType == .typeDirectory,
              let device = values[.systemNumber] as? NSNumber,
              let inode = values[.systemFileNumber] as? NSNumber else { throw ChangeError.invalidPath(root.path) }
        return (device.uint64Value, inode.uint64Value)
    }

    private func perform(snapshot: ProjectSnapshot, candidates: [RefactorCandidate]) async throws -> SwiftScopeValidationResult {
        try Task.checkCancellation()
        guard maxTotalBytes > 0, (1...200).contains(snapshot.files.count),
              !candidates.isEmpty, candidates.count <= snapshot.files.count else { throw ProviderError.invalidConfiguration }
        let root = snapshot.root.standardizedFileURL.resolvingSymlinksInPath()
        let rootID = try identity(root)
        var seen: Set<String> = []
        for file in snapshot.files {
            guard seen.insert(file.relativePath.precomposedStringWithCanonicalMapping.lowercased()).inserted,
                  file.relativePath.hasSuffix(".swift"), (0...1_048_576).contains(file.byteCount) else { throw ProviderError.invalidConfiguration }
        }
        var replacements: [String: RefactorCandidate] = [:]
        for candidate in candidates {
            let item = candidate.replacement
            guard replacements[item.relativePath] == nil,
                  let file = snapshot.files.first(where: { $0.relativePath == item.relativePath }),
                  file.sha256 == item.expectedOriginalSHA256 else { throw ProviderError.invalidConfiguration }
            replacements[item.relativePath] = candidate
        }
        var sources: [Data] = []
        var evidence: [SwiftScopeValidationResult.File] = []
        let files = snapshot.files.sorted { $0.relativePath < $1.relativePath }
        var total = 0
        var unsupported = false
        for file in files {
            try Task.checkCancellation()
            let url = try ChangeValidator.file(root: root, relativePath: file.relativePath)
            let original = try StegoResourceLoader.readRegularFile(from: url, maxBytes: 1_048_576)
            guard original.count == file.byteCount, FileDigest.sha256(original) == file.sha256 else { throw ChangeError.conflict(file.relativePath) }
            let data = replacements[file.relativePath]?.replacement.replacement ?? original
            guard data.count <= 1_048_576, data.count <= maxTotalBytes - total else { throw CandidateError.outputLimit }
            total += data.count
            guard let text = String(data: data, encoding: .utf8), !data.contains(0) else { throw CandidateError.invalidText }
            if ["import", "@", "#", "\\u{", "`", "macro"].contains(where: text.contains) { unsupported = true }
            sources.append(data)
            evidence.append(.init(relativePath: file.relativePath, originalSHA256: file.sha256, effectiveSHA256: FileDigest.sha256(data)))
        }
        func result(_ status: SyntaxValidationStatus) -> SwiftScopeValidationResult {
            .init(status: status, files: evidence, rootDevice: rootID.0, rootInode: rootID.1)
        }
        if unsupported { return result(.unsupported) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionScope-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path]
        do {
            let version = try await OwnedProcessRunner.run(executable: executable, arguments: ["swiftc", "--version"],
                directory: directory, environment: environment, maxOutputBytes: 65_536, timeout: timeout)
            guard version.exitCode == 0 else { return result(.unavailable) }
            let sdk = try await OwnedProcessRunner.run(executable: executable, arguments: ["--sdk", "macosx", "--show-sdk-path"],
                directory: directory, environment: environment, maxOutputBytes: 16_384, timeout: timeout)
            guard sdk.exitCode == 0, let path = String(data: sdk.output, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  path.hasPrefix("/"), !path.contains("\n"), FileManager.default.fileExists(atPath: path) else { return result(.unavailable) }
            var inputs: [String] = []
            for (index, source) in sources.enumerated() {
                let url = directory.appendingPathComponent("Source\(index).swift")
                try source.write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                inputs.append(url.path)
            }
            let process = try await OwnedProcessRunner.run(executable: executable,
                arguments: ["swiftc", "-frontend", "-typecheck", "-parse-as-library", "-module-name", "ConfutionScope", "-sdk", path,
                            "-module-cache-path", directory.appendingPathComponent("ModuleCache").path] + inputs,
                directory: directory, environment: environment, maxOutputBytes: 65_536, timeout: timeout)
            try Task.checkCancellation()
            let currentID = try identity(root)
            guard currentID == rootID else { throw ChangeError.invalidPath(root.path) }
            for file in files {
                let url = try ChangeValidator.file(root: root, relativePath: file.relativePath)
                guard FileDigest.sha256(try StegoResourceLoader.readRegularFile(from: url, maxBytes: 1_048_576)) == file.sha256 else { throw ChangeError.conflict(file.relativePath) }
            }
            return result(process.exitCode == 0 ? .passed : .failed)
        } catch is CancellationError { throw CancellationError() }
        catch OwnedProcessError.timedOut { return result(.timedOut) }
        catch let error as ChangeError { throw error }
        catch { return result(.unavailable) }
    }
}
