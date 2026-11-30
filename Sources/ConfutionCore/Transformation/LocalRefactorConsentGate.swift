import Foundation

public struct LocalSourceConsent: Identifiable, Sendable {
    public let id: UUID
    public let snapshot: ProjectSnapshot
    public let paths: [String]
    public let configurationID: UUID
    public let configuration: LocalModelConfiguration
    public let model: URL
    public let executable: URL
    public var saveCheckpoint = false
    public var checkpointID: UUID? = nil
    public var restoredCandidates: [RefactorCandidate] = []
    public var protection: RefactorProtection = .none
    public var chunking: RefactorChunking = .none
}

/// Separate local execution consent: never masquerades as a remote endpoint.
/// File identity is a preflight, not protection from adversarial local TOCTOU.
public actor LocalRefactorConsentGate {
    private struct Identity: Equatable, Codable {
        let device: UInt64
        let inode: UInt64
        let bytes: UInt64
        let modified: Date
    }
    private var pending: (LocalSourceConsent, Identity, Identity)?
    private let checkpointStore: RefactorCheckpointStore?
    private var preparation = UUID()
    public init(checkpointStore: RefactorCheckpointStore? = nil) { self.checkpointStore = checkpointStore }

    public func prepare(snapshot: ProjectSnapshot, paths: [String], configuration: LocalModelConfiguration, saveCheckpoint: Bool = false,
                        protection: RefactorProtection = .none, chunking: RefactorChunking = .none) throws -> LocalSourceConsent {
        pending = nil
        preparation = UUID()
        guard !saveCheckpoint || checkpointStore != nil else { throw ProviderError.invalidConfiguration }
        try Task.checkCancellation()
        let known = Set(snapshot.files.map(\.relativePath))
        guard !paths.isEmpty, paths.count <= 20_000, Set(paths).count == paths.count,
              paths.allSatisfy({ known.contains($0) }) else { throw ProviderError.invalidConfiguration }
        let resolved = try configuration.resolve()
        let approval = LocalSourceConsent(id: UUID(), snapshot: snapshot, paths: paths.sorted(), configurationID: configuration.id, configuration: configuration,
            model: resolved.model, executable: resolved.executable, saveCheckpoint: saveCheckpoint, protection: protection, chunking: chunking)
        pending = (approval, try identity(resolved.model), try identity(resolved.executable))
        return approval
    }

    public func prepareResume(id: UUID, snapshot: ProjectSnapshot, paths: [String], configuration: LocalModelConfiguration,
                              protection: RefactorProtection = .none, chunking: RefactorChunking = .none) async throws -> LocalSourceConsent {
        let base = try prepare(snapshot: snapshot, paths: paths, configuration: configuration, saveCheckpoint: true, protection: protection, chunking: chunking)
        guard let (_, model, runtime) = pending, let checkpointStore else { throw ProviderError.invalidConfiguration }
        pending = nil
        let request = preparation
        let state = try await checkpointStore.resume(id: id, snapshot: snapshot, paths: paths,
            provenance: provenance(base, model: model, runtime: runtime))
        try Task.checkCancellation()
        guard preparation == request else { throw CancellationError() }
        let approval = LocalSourceConsent(id: base.id, snapshot: snapshot, paths: state.remainingPaths, configurationID: configuration.id,
            configuration: configuration, model: base.model, executable: base.executable,
            saveCheckpoint: true, checkpointID: id, restoredCandidates: state.candidates, protection: protection, chunking: chunking)
        pending = (approval, model, runtime)
        return approval
    }

    public func discard(id: UUID) { if pending?.0.id == id { pending = nil; preparation = UUID() } }

    public func confirm(id: UUID, beforeRequest: (@Sendable () throws -> Void)? = nil) async throws -> RefactorResult {
        try Task.checkCancellation()
        guard let (approval, modelIdentity, runtimeIdentity) = pending, approval.id == id else { throw ProviderError.invalidConfiguration }
        pending = nil
        guard try identity(approval.model) == modelIdentity, try identity(approval.executable) == runtimeIdentity else {
            throw ProviderError.invalidConfiguration
        }
        let backend = GGUFModelBackend(model: approval.model, executable: approval.executable)
        let provenance = try provenance(approval, model: modelIdentity, runtime: runtimeIdentity)
        var checkpointID = approval.checkpointID
        if let id = checkpointID, let checkpointStore {
            let state = try await checkpointStore.resume(id: id, snapshot: approval.snapshot,
                paths: approval.paths + approval.restoredCandidates.map(\.replacement.relativePath), provenance: provenance)
            guard state.remainingPaths == approval.paths,
                  state.candidates.map(\.replacement.replacement) == approval.restoredCandidates.map(\.replacement.replacement),
                  state.candidates.map(\.replacement.relativePath) == approval.restoredCandidates.map(\.replacement.relativePath) else { throw ProviderError.invalidConfiguration }
        } else if approval.saveCheckpoint {
            guard let checkpointStore else { throw ProviderError.invalidConfiguration }
            checkpointID = try await checkpointStore.create(snapshot: approval.snapshot, paths: approval.paths, provenance: provenance)
        }
        let retained = approval.restoredCandidates.reduce(0) { $0 + $1.replacement.replacement.count }
        guard retained < 33_554_432 || approval.paths.isEmpty else { throw CandidateError.outputLimit }
        try Task.checkCancellation()
        // Recheck after checkpoint I/O; the runtime must still match consent.
        guard try identity(approval.model) == modelIdentity, try identity(approval.executable) == runtimeIdentity else { throw ProviderError.invalidConfiguration }
        let store = checkpointStore
        let id = checkpointID
        let result = try await RefactorCoordinator().generate(snapshot: approval.snapshot, paths: approval.paths, backend: backend,
            provenance: provenance, maxTotalCandidateBytes: max(1, 33_554_432 - retained), protection: approval.protection, chunking: approval.chunking, beforeRequest: beforeRequest, onCandidate: { candidate in
                if let id, let store { try await store.record(candidate, id: id) }
            })
        return RefactorResult(candidates: approval.restoredCandidates + result.candidates, failures: result.failures, checkpointID: checkpointID)
    }

    private func provenance(_ approval: LocalSourceConsent, model: Identity, runtime: Identity) throws -> CandidateProvenance {
        struct Binding: Encodable { let configuration: LocalModelConfiguration; let model: Identity; let runtime: Identity }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let digest = FileDigest.sha256(try encoder.encode(Binding(configuration: approval.configuration, model: model, runtime: runtime)))
        return .init(providerID: approval.configurationID, modelID: approval.model.path, templateVersion: approval.chunking.templateVersion(base: approval.protection.templateVersion(base: "refactor-v1-local-" + digest)))
    }

    private func identity(_ url: URL) throws -> Identity {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let device = attributes[.systemNumber] as? UInt64, let inode = attributes[.systemFileNumber] as? UInt64,
              let bytes = attributes[.size] as? UInt64, let modified = attributes[.modificationDate] as? Date else {
            throw ProviderError.invalidConfiguration
        }
        return Identity(device: device, inode: inode, bytes: bytes, modified: modified)
    }
}
