import Foundation

public actor ProviderManager {
    private let store: ProviderStore
    private let credentials: any CredentialStore
    private var saving = false

    public init(store: ProviderStore, credentials: any CredentialStore) {
        self.store = store
        self.credentials = credentials
    }

    public func load() async throws -> [ProviderConfiguration] { try await store.load() }

    @discardableResult
    public func save(_ provider: ProviderConfiguration, replacementCredential: String?) async throws -> ProviderConfiguration {
        guard !saving else { throw ProviderError.invalidConfiguration }
        saving = true
        defer { saving = false }
        try provider.validate()
        var providers = try await store.load()
        let old = providers.first { $0.id == provider.id }
        var published = provider
        // Stage endpoint credentials under a fresh identity. If publication fails,
        // the old on-disk endpoint can never resolve the replacement secret.
        if let old, old.baseURL != provider.baseURL || old.kind != provider.kind {
            published.id = UUID()
        }
        if let replacementCredential, !replacementCredential.isEmpty {
            try await credentials.set(replacementCredential, providerID: published.id)
        }
        if let index = providers.firstIndex(where: { $0.id == provider.id }) { providers[index] = published }
        else { providers.append(published) }
        try await store.save(providers)
        return published
    }
}
