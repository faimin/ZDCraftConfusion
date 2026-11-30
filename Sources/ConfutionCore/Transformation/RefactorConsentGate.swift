import Foundation

public struct SourceTransmissionConsent: Identifiable, Sendable {
    public let id: UUID
    public let snapshot: ProjectSnapshot
    public let paths: [String]
    public let provider: ProviderConfiguration
    public var saveCheckpoint = false
    public var checkpointID: UUID? = nil
    public var restoredCandidates: [RefactorCandidate] = []
    public var protection: RefactorProtection = .none
    public var chunking: RefactorChunking = .none
}

/// One pending immutable scope; preparing another scope invalidates the old approval.
public actor RefactorConsentGate {
    private var pending: SourceTransmissionConsent?
    private let checkpointStore: RefactorCheckpointStore?
    private var preparation = UUID()
    public init(checkpointStore: RefactorCheckpointStore? = nil) { self.checkpointStore = checkpointStore }

    public func prepare(snapshot: ProjectSnapshot, paths: [String], provider: ProviderConfiguration, saveCheckpoint: Bool = false,
                        protection: RefactorProtection = .none, chunking: RefactorChunking = .none) throws -> SourceTransmissionConsent {
        pending = nil
        preparation = UUID()
        guard !saveCheckpoint || checkpointStore != nil else { throw ProviderError.invalidConfiguration }
        try provider.validate()
        let known = Set(snapshot.files.map(\.relativePath))
        guard !paths.isEmpty, paths.count <= 20_000, Set(paths).count == paths.count,
              paths.allSatisfy({ known.contains($0) }) else { throw ProviderError.invalidConfiguration }
        let consent = SourceTransmissionConsent(id: UUID(), snapshot: snapshot, paths: paths.sorted(), provider: provider, saveCheckpoint: saveCheckpoint, protection: protection, chunking: chunking)
        pending = consent
        return consent
    }

    public func prepareResume(id: UUID, snapshot: ProjectSnapshot, paths: [String], provider: ProviderConfiguration,
                              protection: RefactorProtection = .none, chunking: RefactorChunking = .none) async throws -> SourceTransmissionConsent {
        pending = nil
        let request = UUID()
        preparation = request
        try provider.validate()
        guard let checkpointStore else { throw ProviderError.invalidConfiguration }
        let state = try await checkpointStore.resume(id: id, snapshot: snapshot, paths: paths, provenance: .init(providerID: provider.id, modelID: provider.modelID, templateVersion: chunking.templateVersion(base: protection.templateVersion(base: "refactor-v1"))))
        try Task.checkCancellation()
        guard preparation == request else { throw CancellationError() }
        let consent = SourceTransmissionConsent(id: UUID(), snapshot: snapshot, paths: state.remainingPaths, provider: provider,
            saveCheckpoint: true, checkpointID: id, restoredCandidates: state.candidates, protection: protection, chunking: chunking)
        pending = consent
        return consent
    }

    public func discard() { pending = nil; preparation = UUID() }
    public func discard(id: UUID) {
        if pending?.id == id { pending = nil }
    }

    public func confirm(id: UUID, backend: any ModelBackend, beforeRequest: (@Sendable () throws -> Void)? = nil) async throws -> RefactorResult {
        try Task.checkCancellation()
        guard let consent = pending, consent.id == id else { throw ProviderError.invalidConfiguration }
        pending = nil
        let provenance = CandidateProvenance(providerID: consent.provider.id, modelID: consent.provider.modelID,
            templateVersion: consent.chunking.templateVersion(base: consent.protection.templateVersion(base: "refactor-v1")))
        var checkpointID = consent.checkpointID
        if consent.saveCheckpoint, checkpointID == nil {
            guard let checkpointStore else { throw ProviderError.invalidConfiguration }
            checkpointID = try await checkpointStore.create(snapshot: consent.snapshot, paths: consent.paths, provenance: provenance)
        }
        let id = checkpointID
        let store = checkpointStore
        if let id = consent.checkpointID, let store {
            let state = try await store.resume(id: id, snapshot: consent.snapshot,
                paths: consent.paths + consent.restoredCandidates.map(\.replacement.relativePath), provenance: provenance)
            guard state.remainingPaths == consent.paths,
                  state.candidates.count == consent.restoredCandidates.count,
                  zip(state.candidates, consent.restoredCandidates).allSatisfy({ left, right in
                      left.provenance == right.provenance && left.replacement.relativePath == right.replacement.relativePath &&
                      left.replacement.expectedOriginalSHA256 == right.replacement.expectedOriginalSHA256 &&
                      left.replacement.replacement == right.replacement.replacement
                  }) else { throw ProviderError.invalidConfiguration }
        }
        try Task.checkCancellation()
        let retained = consent.restoredCandidates.reduce(0) { $0 + $1.replacement.replacement.count }
        guard retained < 33_554_432 || consent.paths.isEmpty else { throw CandidateError.outputLimit }
        var result = try await RefactorCoordinator().generate(snapshot: consent.snapshot, paths: consent.paths, backend: backend,
            provenance: provenance, maxTotalCandidateBytes: max(1, 33_554_432 - retained), protection: consent.protection, chunking: consent.chunking, beforeRequest: beforeRequest, onCandidate: { candidate in
                if let id, let store { try await store.record(candidate, id: id) }
            })
        result = RefactorResult(candidates: consent.restoredCandidates + result.candidates, failures: result.failures, checkpointID: checkpointID)
        return result
    }
}
