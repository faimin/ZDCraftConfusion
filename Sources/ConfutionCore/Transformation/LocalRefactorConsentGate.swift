import Foundation

public struct LocalSourceConsent: Identifiable, Sendable {
    public let id: UUID
    public let snapshot: ProjectSnapshot
    public let paths: [String]
    public let configurationID: UUID
    public let configuration: LocalModelConfiguration
    public let model: URL
    public let executable: URL
}

/// Separate local execution consent: never masquerades as a remote endpoint.
/// File identity is a preflight, not protection from adversarial local TOCTOU.
public actor LocalRefactorConsentGate {
    private struct Identity: Equatable {
        let device: UInt64
        let inode: UInt64
        let bytes: UInt64
        let modified: Date
    }
    private var pending: (LocalSourceConsent, Identity, Identity)?
    public init() {}

    public func prepare(snapshot: ProjectSnapshot, paths: [String], configuration: LocalModelConfiguration) throws -> LocalSourceConsent {
        pending = nil
        try Task.checkCancellation()
        let known = Set(snapshot.files.map(\.relativePath))
        guard !paths.isEmpty, paths.count <= 20_000, Set(paths).count == paths.count,
              paths.allSatisfy({ known.contains($0) }) else { throw ProviderError.invalidConfiguration }
        let resolved = try configuration.resolve()
        let approval = LocalSourceConsent(id: UUID(), snapshot: snapshot, paths: paths.sorted(), configurationID: configuration.id, configuration: configuration,
            model: resolved.model, executable: resolved.executable)
        pending = (approval, try identity(resolved.model), try identity(resolved.executable))
        return approval
    }

    public func discard(id: UUID) { if pending?.0.id == id { pending = nil } }

    public func confirm(id: UUID) async throws -> RefactorResult {
        try Task.checkCancellation()
        guard let (approval, modelIdentity, runtimeIdentity) = pending, approval.id == id else { throw ProviderError.invalidConfiguration }
        pending = nil
        guard try identity(approval.model) == modelIdentity, try identity(approval.executable) == runtimeIdentity else {
            throw ProviderError.invalidConfiguration
        }
        let backend = GGUFModelBackend(model: approval.model, executable: approval.executable)
        return try await RefactorCoordinator().generate(snapshot: approval.snapshot, paths: approval.paths, backend: backend,
            provenance: .init(providerID: approval.configurationID, modelID: approval.model.path, templateVersion: "refactor-v1"))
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
