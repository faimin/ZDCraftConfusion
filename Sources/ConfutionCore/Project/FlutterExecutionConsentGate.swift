import Foundation

public struct FlutterExecutionConsent: Identifiable, Sendable {
    public let id: UUID
    public let root: URL
    public let executable: URL
    public let checks: Set<FlutterProjectCheck>
    public let manifestSHA256: String
    public let originalSHA256ByPath: [String: String]
    public let effectiveSHA256ByPath: [String: String]
    public let candidatePaths: [String]
    public let executionWarning = "Trusted tools/tests may access network, download SDK assets or write outside private copies. --no-pub is not offline enforcement. Only the direct child is owned; descendants may outlive cancellation."
}

/// One-shot Core execution gate, not a sandbox or native execution entry.
public actor FlutterExecutionConsentGate {
    private struct RootIdentity: Equatable, Sendable {
        let resolved: URL
        let device: UInt64
        let inode: UInt64
    }
    private struct RuntimeIdentity: Equatable, Sendable {
        let resolved: URL
        let device: UInt64
        let inode: UInt64
        let bytes: UInt64
        let modified: Date
    }
    private struct Pending: Sendable {
        let consent: FlutterExecutionConsent
        let project: FlutterProject
        let candidates: [RefactorCandidate]
        let runtime: RuntimeIdentity
        let root: RootIdentity
    }
    private let executable: URL
    private var pending: Pending?
    private var preparation = UUID()

    public init(executable: URL) { self.executable = executable }

    public func prepare(_ project: FlutterProject, checks: Set<FlutterProjectCheck>, candidates: [RefactorCandidate] = []) async throws -> FlutterExecutionConsent {
        pending = nil
        let token = UUID()
        preparation = token
        try Task.checkCancellation()
        guard !checks.isEmpty else { throw ProviderError.invalidConfiguration }
        let runtime = try Self.identity(executable)
        let root = try Self.rootIdentity(project.snapshot.root)
        // Empty check selection performs all bounded source/overlay preflight,
        // without invoking an executable or acquiring dependencies.
        let evidence = try await FlutterProjectValidator(executable: executable).validate(project, checks: [], candidates: candidates)
        try Task.checkCancellation()
        guard preparation == token, try Self.identity(executable) == runtime,
              try Self.rootIdentity(project.snapshot.root) == root else { throw ProviderError.invalidConfiguration }
        let consent = FlutterExecutionConsent(id: UUID(), root: project.snapshot.root, executable: executable, checks: checks,
            manifestSHA256: evidence.manifestSHA256, originalSHA256ByPath: evidence.originalSHA256ByPath,
            effectiveSHA256ByPath: evidence.effectiveSHA256ByPath, candidatePaths: candidates.map(\.replacement.relativePath).sorted())
        pending = Pending(consent: consent, project: project, candidates: candidates, runtime: runtime, root: root)
        return consent
    }

    public func discard(id: UUID) {
        if pending?.consent.id == id { pending = nil; preparation = UUID() }
    }

    public func confirm(id: UUID, acknowledgesTrustedExecution: Bool) async throws -> FlutterProjectValidationResult {
        guard let approval = pending, approval.consent.id == id else { throw ProviderError.invalidConfiguration }
        pending = nil
        preparation = UUID()
        try Task.checkCancellation()
        guard acknowledgesTrustedExecution else { throw ProviderError.invalidConfiguration }
        let executable = self.executable
        let runtime = approval.runtime
        guard try Self.identity(executable) == runtime,
              try Self.rootIdentity(approval.project.snapshot.root) == approval.root else { throw ProviderError.invalidConfiguration }
        return try await FlutterProjectValidator(executable: executable).validate(approval.project, checks: approval.consent.checks,
            candidates: approval.candidates, beforeExecution: {
                guard try Self.identity(executable) == runtime,
                      try Self.rootIdentity(approval.project.snapshot.root) == approval.root else { throw ProviderError.invalidConfiguration }
            })
    }

    private static func rootIdentity(_ url: URL) throws -> RootIdentity {
        guard url.isFileURL else { throw ProviderError.invalidConfiguration }
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        let values = try FileManager.default.attributesOfItem(atPath: resolved.path)
        guard values[.type] as? FileAttributeType == .typeDirectory,
              let device = values[.systemNumber] as? NSNumber, let inode = values[.systemFileNumber] as? NSNumber else {
            throw ProviderError.invalidConfiguration
        }
        return .init(resolved: resolved, device: device.uint64Value, inode: inode.uint64Value)
    }

    private static func identity(_ url: URL) throws -> RuntimeIdentity {
        guard url.isFileURL, !url.path.contains("\0"), FileManager.default.isExecutableFile(atPath: url.path) else {
            throw ProviderError.invalidConfiguration
        }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        let values = try FileManager.default.attributesOfItem(atPath: resolved.path)
        guard values[.type] as? FileAttributeType == .typeRegular,
              let device = values[.systemNumber] as? NSNumber, let inode = values[.systemFileNumber] as? NSNumber,
              let bytes = values[.size] as? NSNumber, let modified = values[.modificationDate] as? Date else {
            throw ProviderError.invalidConfiguration
        }
        return .init(resolved: resolved, device: device.uint64Value, inode: inode.uint64Value, bytes: bytes.uint64Value, modified: modified)
    }
}
