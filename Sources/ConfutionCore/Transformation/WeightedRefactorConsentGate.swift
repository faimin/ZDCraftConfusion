import Foundation

public struct WeightedSourceConsent: Identifiable, Sendable {
    public let id: UUID
    public let snapshot: ProjectSnapshot
    public let assignments: [ProviderPathAssignment]
    public var protection: RefactorProtection = .none
    public var chunking: RefactorChunking = .none
}

/// Consumes exactly the internally retained per-destination scope once.
/// Does not retry through a different destination or implicitly persist source.
public actor WeightedRefactorConsentGate {
    private var pending: WeightedSourceConsent?
    public init() {}

    public func prepare(snapshot: ProjectSnapshot, paths: [String], providers: [WeightedProvider],
                        protection: RefactorProtection = .none, chunking: RefactorChunking = .none) throws -> WeightedSourceConsent {
        pending = nil
        try Task.checkCancellation()
        let known = Set(snapshot.files.map(\.relativePath))
        guard paths.allSatisfy({ known.contains($0) }) else { throw ProviderError.invalidConfiguration }
        let assignments = try WeightedProviderPlan.assign(paths: paths, providers: providers)
        let consent = WeightedSourceConsent(id: UUID(), snapshot: snapshot, assignments: assignments, protection: protection, chunking: chunking)
        pending = consent
        return consent
    }

    public func discard(id: UUID) { if pending?.id == id { pending = nil } }

    public func confirm(id: UUID, backends: [UUID: any ModelBackend],
                        beforeRequest: (@Sendable () throws -> Void)? = nil) async throws -> RefactorResult {
        try Task.checkCancellation()
        guard let consent = pending, consent.id == id else { throw ProviderError.invalidConfiguration }
        pending = nil
        guard Set(backends.keys) == Set(consent.assignments.map(\.provider.id)) else { throw ProviderError.invalidConfiguration }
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
        var candidates: [RefactorCandidate] = []
        var failures: [RefactorFailure] = []
        var retained = 0
        for assignment in consent.assignments {
            try Task.checkCancellation()
            try beforeRequest?()
            guard retained < 33_554_432 else {
                failures += assignment.paths.map { .init(relativePath: $0, reason: RefactorFailureKind.aggregateLimit.message, kind: .aggregateLimit) }
                continue
            }
            guard let backend = backends[assignment.provider.id] else { throw ProviderError.invalidConfiguration }
            let result = try await RefactorCoordinator().generate(snapshot: consent.snapshot, paths: assignment.paths,
                backend: backend, provenance: .init(providerID: assignment.provider.id, modelID: assignment.provider.modelID, templateVersion: consent.chunking.templateVersion(base: consent.protection.templateVersion(base: "refactor-v1"))),
                maxTotalCandidateBytes: 33_554_432 - retained, protection: consent.protection, chunking: consent.chunking, beforeRequest: beforeRequest)
            retained += result.candidates.reduce(0) { $0 + $1.replacement.replacement.count }
            candidates += result.candidates
            failures += result.failures
        }
        return .init(candidates: candidates, failures: failures)
    }
}
