import Foundation

private actor SyntaxProcessPermit {
    static let shared = SyntaxProcessPermit()
    private var active = false
    func acquire() -> Bool {
        guard !active else { return false }
        active = true
        return true
    }
    func release() { active = false }
}

public enum SyntaxValidationStatus: String, Sendable {
    case passed, failed, unsupported, unavailable, timedOut
}

public struct SyntaxValidationResult: Sendable {
    public enum Language: Sendable { case swift, dart }
    public let replacementSHA256: String
    public let status: SyntaxValidationStatus
    public let language: Language

    public init(replacementSHA256: String, status: SyntaxValidationStatus, language: Language = .swift) {
        self.replacementSHA256 = replacementSHA256
        self.status = status
        self.language = language
    }
}

/// Parse only. Does not type-check, build, load project plugins or execute source.
public actor SwiftSyntaxValidator {
    private let executable: URL
    private let timeout: Duration
    private let maxInputBytes: Int
    private let typecheck: Bool

    public init() {
        executable = URL(fileURLWithPath: "/usr/bin/xcrun")
        timeout = .seconds(15)
        maxInputBytes = 1_048_576
        typecheck = false
    }

    init(executable: URL = URL(fileURLWithPath: "/usr/bin/xcrun"), timeout: Duration = .seconds(15), maxInputBytes: Int = 1_048_576, typecheck: Bool = false) {
        self.executable = executable
        self.timeout = timeout
        self.maxInputBytes = maxInputBytes
        self.typecheck = typecheck
    }

    public func validate(_ candidate: RefactorCandidate) async throws -> SyntaxValidationResult {
        guard await SyntaxProcessPermit.shared.acquire() else {
            throw ProviderError.invalidConfiguration
        }
        do {
            let value = try await performValidation(candidate)
            await SyntaxProcessPermit.shared.release()
            return value
        } catch {
            await SyntaxProcessPermit.shared.release()
            throw error
        }
    }

    private func performValidation(_ candidate: RefactorCandidate) async throws -> SyntaxValidationResult {
        try Task.checkCancellation()
        let data = candidate.replacement.replacement
        guard maxInputBytes > 0, data.count <= maxInputBytes else { throw CandidateError.outputLimit }
        let hash = FileDigest.sha256(data)
        func result(_ status: SyntaxValidationStatus) -> SyntaxValidationResult {
            .init(replacementSHA256: hash, status: status)
        }
        guard URL(fileURLWithPath: candidate.replacement.relativePath).pathExtension.lowercased() == "swift" else { return result(.unsupported) }
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return result(.unavailable) }
        var sdkArguments: [String] = []
        do {
            let probe = try await OwnedProcessRunner.run(executable: executable, arguments: ["swiftc", "--version"],
                directory: FileManager.default.temporaryDirectory,
                environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"], maxOutputBytes: 65_536, timeout: timeout)
            guard probe.exitCode == 0 else { return result(.unavailable) }
            if typecheck {
                let sdk = try await OwnedProcessRunner.run(executable: executable,
                    arguments: ["--sdk", "macosx", "--show-sdk-path"], directory: FileManager.default.temporaryDirectory,
                    environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"], maxOutputBytes: 16_384, timeout: timeout)
                guard sdk.exitCode == 0,
                      let path = String(data: sdk.output, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      path.hasPrefix("/"), !path.contains("\n"),
                      FileManager.default.fileExists(atPath: path) else { return result(.unavailable) }
                sdkArguments = ["-sdk", path]
            }
        } catch is CancellationError { throw CancellationError() }
        catch OwnedProcessError.timedOut { return result(.timedOut) }
        catch { return result(.unavailable) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionParse-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let source = directory.appendingPathComponent("Candidate.swift")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: directory)
        }
        try data.write(to: source, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.path)
        // Do not inherit plugin/search-path/compiler-injection environment overrides.
        do {
            let process = try await OwnedProcessRunner.run(executable: executable,
                arguments: typecheck
                    ? ["swiftc", "-frontend", "-typecheck"] + sdkArguments + ["-module-cache-path", directory.appendingPathComponent("ModuleCache").path, source.path]
                    : ["swiftc", "-frontend", "-parse", source.path], directory: directory,
                environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path],
                maxOutputBytes: 65_536, timeout: timeout)
            try Task.checkCancellation()
            return result(process.exitCode == 0 ? .passed : .failed)
        } catch is CancellationError { throw CancellationError() }
        catch OwnedProcessError.timedOut { return result(.timedOut) }
        catch { return result(.unavailable) }
    }
}
