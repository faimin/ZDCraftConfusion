import Foundation

public struct SourceTransmissionConsent: Identifiable, Sendable {
    public let id: UUID
    public let snapshot: ProjectSnapshot
    public let paths: [String]
    public let provider: ProviderConfiguration
}

/// One pending immutable scope; preparing another scope invalidates the old approval.
public actor RefactorConsentGate {
    private var pending: SourceTransmissionConsent?
    public init() {}

    public func prepare(snapshot: ProjectSnapshot, paths: [String], provider: ProviderConfiguration) throws -> SourceTransmissionConsent {
        pending = nil
        try provider.validate()
        let known = Set(snapshot.files.map(\.relativePath))
        guard !paths.isEmpty, paths.count <= 20_000, Set(paths).count == paths.count,
              paths.allSatisfy({ known.contains($0) }) else { throw ProviderError.invalidConfiguration }
        let consent = SourceTransmissionConsent(id: UUID(), snapshot: snapshot, paths: paths.sorted(), provider: provider)
        pending = consent
        return consent
    }

    public func discard() { pending = nil }
    public func discard(id: UUID) {
        if pending?.id == id { pending = nil }
    }

    public func confirm(id: UUID, backend: any ModelBackend) async throws -> RefactorResult {
        try Task.checkCancellation()
        guard let consent = pending, consent.id == id else { throw ProviderError.invalidConfiguration }
        pending = nil
        return try await RefactorCoordinator().generate(snapshot: consent.snapshot, paths: consent.paths, backend: backend,
            provenance: .init(providerID: consent.provider.id, modelID: consent.provider.modelID, templateVersion: "refactor-v1"))
    }
}
