import Foundation
import Darwin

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
    public let replacementSHA256: String
    public let status: SyntaxValidationStatus
}

/// Parse only. Does not type-check, build, load project plugins or execute source.
public actor SwiftSyntaxValidator {
    private let executable: URL
    private let timeout: Duration
    private let maxInputBytes: Int

    public init() {
        executable = URL(fileURLWithPath: "/usr/bin/xcrun")
        timeout = .seconds(15)
        maxInputBytes = 1_048_576
    }

    init(executable: URL = URL(fileURLWithPath: "/usr/bin/xcrun"), timeout: Duration = .seconds(15), maxInputBytes: Int = 1_048_576) {
        self.executable = executable
        self.timeout = timeout
        self.maxInputBytes = maxInputBytes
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
        let probe = Process()
        probe.executableURL = executable
        probe.arguments = ["swiftc", "--version"]
        probe.standardInput = FileHandle.nullDevice
        probe.standardOutput = FileHandle.nullDevice
        probe.standardError = FileHandle.nullDevice
        probe.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        defer {
            if probe.isRunning { kill(probe.processIdentifier, SIGKILL); probe.waitUntilExit() }
        }
        do { try probe.run() } catch { return result(.unavailable) }
        let probeDeadline = ContinuousClock.now.advanced(by: timeout)
        while probe.isRunning {
            try Task.checkCancellation()
            if ContinuousClock.now >= probeDeadline { return result(.timedOut) }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard probe.terminationReason == .exit, probe.terminationStatus == 0 else { return result(.unavailable) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionParse-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let source = directory.appendingPathComponent("Candidate.swift")
        let process = Process()
        defer {
            if process.isRunning { kill(process.processIdentifier, SIGKILL); process.waitUntilExit() }
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: directory)
        }
        try data.write(to: source, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.path)
        process.executableURL = executable
        process.arguments = ["swiftc", "-frontend", "-parse", source.path]
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        // Do not inherit plugin/search-path/compiler-injection environment overrides.
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path]
        do { try process.run() }
        catch { return result(.unavailable) }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while process.isRunning {
            try Task.checkCancellation()
            if clock.now >= deadline { return result(.timedOut) }
            try await Task.sleep(for: .milliseconds(25))
        }
        try Task.checkCancellation()
        guard process.terminationReason == .exit else { return result(.unavailable) }
        return result(process.terminationStatus == 0 ? .passed : .failed)
    }
}
