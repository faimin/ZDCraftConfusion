import Foundation

public struct WeightedSourceConsent: Identifiable, Sendable {
    public let id: UUID
    public let snapshot: ProjectSnapshot
    public let assignments: [ProviderPathAssignment]
    public var protection: RefactorProtection = .none
    public var chunking: RefactorChunking = .none
    public var saveCheckpoint = false
    /// Resume only: one existing checkpoint per destination provider ID.
    public var checkpointIDs: [UUID: UUID] = [:]
    public var restoredCandidates: [RefactorCandidate] = []
}

/// Consumes exactly the internally retained per-destination scope once.
/// Does not retry through a different destination or implicitly persist source.
/// Optional checkpoints are one per destination, each bound to that provider's provenance and
/// exact paths; resume keeps every remaining file with its recorded destination.
public actor WeightedRefactorConsentGate {
    private var pending: WeightedSourceConsent?
    private var preparation = UUID()
    private let checkpointStore: RefactorCheckpointStore?
    public init(checkpointStore: RefactorCheckpointStore? = nil) { self.checkpointStore = checkpointStore }

    public func prepare(snapshot: ProjectSnapshot, paths: [String], providers: [WeightedProvider],
                        saveCheckpoint: Bool = false,
                        protection: RefactorProtection = .none, chunking: RefactorChunking = .none) throws -> WeightedSourceConsent {
        pending = nil
        preparation = UUID()
        try Task.checkCancellation()
        guard !saveCheckpoint || checkpointStore != nil else { throw ProviderError.invalidConfiguration }
        let known = Set(snapshot.files.map(\.relativePath))
        guard paths.allSatisfy({ known.contains($0) }) else { throw ProviderError.invalidConfiguration }
        let assignments = try WeightedProviderPlan.assign(paths: paths, providers: providers)
        let consent = WeightedSourceConsent(id: UUID(), snapshot: snapshot, assignments: assignments, protection: protection,
            chunking: chunking, saveCheckpoint: saveCheckpoint)
        pending = consent
        return consent
    }

    /// Every supplied provider must own exactly one listed checkpoint and vice versa.
    public func prepareResume(ids: [UUID], snapshot: ProjectSnapshot, providers: [ProviderConfiguration],
                              protection: RefactorProtection = .none, chunking: RefactorChunking = .none) async throws -> WeightedSourceConsent {
        pending = nil
        let request = UUID()
        preparation = request
        guard let checkpointStore, (1...16).contains(ids.count), Set(ids).count == ids.count,
              providers.count == ids.count, Set(providers.map(\.id)).count == providers.count else { throw ProviderError.invalidConfiguration }
        for provider in providers { try provider.validate() }
        var assignments: [ProviderPathAssignment] = []
        var checkpointIDs: [UUID: UUID] = [:]
        var restored: [RefactorCandidate] = []
        var seenPaths: Set<String> = []
        for id in ids {
            let summary = try await checkpointStore.summary(id: id)
            guard let provider = providers.first(where: { $0.id == summary.provenance.providerID }),
                  checkpointIDs[provider.id] == nil else { throw ProviderError.invalidConfiguration }
            let state = try await checkpointStore.resume(id: id, snapshot: snapshot, paths: summary.paths,
                provenance: Self.provenance(provider, protection: protection, chunking: chunking))
            try Task.checkCancellation()
            guard preparation == request else { throw CancellationError() }
            for path in summary.paths { guard seenPaths.insert(path).inserted else { throw ProviderError.invalidConfiguration } }
            checkpointIDs[provider.id] = id
            restored += state.candidates
            if !state.remainingPaths.isEmpty { assignments.append(.init(provider: provider, paths: state.remainingPaths)) }
        }
        let consent = WeightedSourceConsent(id: UUID(), snapshot: snapshot, assignments: assignments, protection: protection,
            chunking: chunking, saveCheckpoint: true, checkpointIDs: checkpointIDs, restoredCandidates: restored)
        pending = consent
        return consent
    }

    public func discard(id: UUID) { if pending?.id == id { pending = nil; preparation = UUID() } }

    private static func provenance(_ provider: ProviderConfiguration, protection: RefactorProtection, chunking: RefactorChunking) -> CandidateProvenance {
        .init(providerID: provider.id, modelID: provider.modelID,
              templateVersion: chunking.templateVersion(base: protection.templateVersion(base: "refactor-v1")))
    }

    public func confirm(id: UUID, backends: [UUID: any ModelBackend],
                        beforeRequest: (@Sendable () throws -> Void)? = nil) async throws -> RefactorResult {
        try Task.checkCancellation()
        guard let consent = pending, consent.id == id else { throw ProviderError.invalidConfiguration }
        pending = nil
        // Every remaining destination needs its backend; no backend outside the reviewed destinations is accepted.
        let remainingProviders = Set(consent.assignments.map(\.provider.id))
        guard remainingProviders.isSubset(of: backends.keys),
              Set(backends.keys).isSubset(of: remainingProviders.union(consent.checkpointIDs.keys)) else { throw ProviderError.invalidConfiguration }
        // Preflight the complete reviewed source scope before contacting any destination.
        let files = Dictionary(consent.snapshot.files.map { ($0.relativePath, $0) }, uniquingKeysWith: { first, _ in first })
        for assignment in consent.assignments {
            for path in assignment.paths {
                try Task.checkCancellation()
                guard let file = files[path] else { throw ProviderError.invalidConfiguration }
                let url = try ChangeValidator.file(root: consent.snapshot.root, relativePath: path)
                let bytes = try StegoResourceLoader.readRegularFile(from: url, maxBytes: 1_048_576)
                guard FileDigest.sha256(bytes) == file.sha256 else { throw ChangeError.conflict(path) }
            }
        }
        var checkpoints = consent.checkpointIDs
        if consent.saveCheckpoint {
            guard let checkpointStore else { throw ProviderError.invalidConfiguration }
            if checkpoints.isEmpty {
                // Every destination's checkpoint exists before the first request.
                for assignment in consent.assignments {
                    checkpoints[assignment.provider.id] = try await checkpointStore.create(snapshot: consent.snapshot,
                        paths: assignment.paths, provenance: Self.provenance(assignment.provider, protection: consent.protection, chunking: consent.chunking))
                }
            } else {
                // Recheck that every resumed checkpoint is unchanged since review.
                var remaining: [UUID: [String]] = [:]
                for assignment in consent.assignments { remaining[assignment.provider.id] = assignment.paths }
                var restoredCount = 0
                for (providerID, checkpointID) in checkpoints {
                    let summary = try await checkpointStore.summary(id: checkpointID)
                    guard summary.provenance.providerID == providerID else { throw ProviderError.invalidConfiguration }
                    let state = try await checkpointStore.resume(id: checkpointID, snapshot: consent.snapshot, paths: summary.paths,
                        provenance: summary.provenance)
                    guard state.remainingPaths == (remaining[providerID] ?? []) else { throw ProviderError.invalidConfiguration }
                    restoredCount += state.candidates.count
                }
                guard restoredCount == consent.restoredCandidates.count else { throw ProviderError.invalidConfiguration }
            }
        }
        try Task.checkCancellation()
        var candidates = consent.restoredCandidates
        var failures: [RefactorFailure] = []
        var retained = candidates.reduce(0) { $0 + $1.replacement.replacement.count }
        let store = checkpointStore
        for assignment in consent.assignments {
            try Task.checkCancellation()
            try beforeRequest?()
            guard retained < 33_554_432 else {
                failures += assignment.paths.map { .init(relativePath: $0, reason: RefactorFailureKind.aggregateLimit.message, kind: .aggregateLimit) }
                continue
            }
            guard let backend = backends[assignment.provider.id] else { throw ProviderError.invalidConfiguration }
            let checkpoint = consent.saveCheckpoint ? checkpoints[assignment.provider.id] : nil
            let result = try await RefactorCoordinator().generate(snapshot: consent.snapshot, paths: assignment.paths,
                backend: backend, provenance: Self.provenance(assignment.provider, protection: consent.protection, chunking: consent.chunking),
                maxTotalCandidateBytes: 33_554_432 - retained, protection: consent.protection, chunking: consent.chunking, beforeRequest: beforeRequest,
                onCandidate: { candidate in
                    if let checkpoint, let store { try await store.record(candidate, id: checkpoint) }
                })
            retained += result.candidates.reduce(0) { $0 + $1.replacement.replacement.count }
            candidates += result.candidates
            failures += result.failures
        }
        var output = RefactorResult(candidates: candidates, failures: failures)
        output.checkpointIDs = consent.saveCheckpoint ? checkpoints.values.sorted { $0.uuidString < $1.uuidString } : []
        return output
    }
}
