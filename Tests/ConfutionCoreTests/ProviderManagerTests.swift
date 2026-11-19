import Foundation
import Testing
@testable import ConfutionCore

private actor TestCredentials: CredentialStore {
    var values: [UUID: String] = [:]
    var fail = false
    var corruptOnSet: URL?
    func corruptConfigurationOnSet(_ file: URL) { corruptOnSet = file }
    func setFail() { fail = true }
    func read(providerID: UUID) -> String? { values[providerID] }
    func set(_ credential: String, providerID: UUID) throws {
        if fail { throw ProviderError.missingCredential }
        values[providerID] = credential
        if let corruptOnSet { try Data("broken".utf8).write(to: corruptOnSet) }
    }
    func delete(providerID: UUID) throws {
        if fail { throw ProviderError.missingCredential }
        values[providerID] = nil
    }
}

struct ProviderManagerTests {
    @Test func failedPublicationCannotExposeNewSecretToOldEndpoint() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let file = directory.url.appendingPathComponent("providers.json")
        let credentials = TestCredentials()
        let manager = ProviderManager(store: ProviderStore(file: file), credentials: credentials)
        var provider = ProviderConfiguration(name: "Test", kind: .openAI, baseURL: URL(string: "https://example.com/v1")!, modelID: "m")
        try await manager.save(provider, replacementCredential: "old")
        let persisted = try Data(contentsOf: file)
        await credentials.corruptConfigurationOnSet(file)
        provider.baseURL = URL(string: "https://other.example/v1")!
        await #expect(throws: (any Error).self) { try await manager.save(provider, replacementCredential: "new") }
        #expect(await credentials.read(providerID: provider.id) == "old")
        try persisted.write(to: file)
        #expect(try await manager.load().first?.baseURL.absoluteString == "https://example.com/v1")
    }
    @Test func savesAndPreservesCredentialOnOrdinaryEdit() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let store = ProviderStore(file: directory.url.appendingPathComponent("providers.json"))
        let credentials = TestCredentials()
        let manager = ProviderManager(store: store, credentials: credentials)
        var provider = ProviderConfiguration(name: "Test", kind: .openAI, baseURL: URL(string: "https://example.com/v1")!, modelID: "m")
        try await manager.save(provider, replacementCredential: "synthetic-token")
        provider.name = "Edited"
        try await manager.save(provider, replacementCredential: nil)
        #expect(try await manager.load() == [provider])
        #expect(await credentials.read(providerID: provider.id) == "synthetic-token")
    }

    @Test func endpointChangeCannotReuseOldSecret() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let credentials = TestCredentials()
        let manager = ProviderManager(store: ProviderStore(file: directory.url.appendingPathComponent("providers.json")), credentials: credentials)
        var provider = ProviderConfiguration(name: "Test", kind: .openAI, baseURL: URL(string: "https://example.com/v1")!, modelID: "m")
        try await manager.save(provider, replacementCredential: "old")
        provider.baseURL = URL(string: "https://other.example/v1")!
        let saved = try await manager.save(provider, replacementCredential: nil)
        #expect(saved.id != provider.id)
        #expect(await credentials.read(providerID: saved.id) == nil)
        #expect(await credentials.read(providerID: provider.id) == "old")
    }

    @Test func replacementEndpointUsesIndependentCredentialIdentity() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let credentials = TestCredentials()
        let manager = ProviderManager(store: ProviderStore(file: directory.url.appendingPathComponent("providers.json")), credentials: credentials)
        var provider = ProviderConfiguration(name: "Test", kind: .openAI, baseURL: URL(string: "https://example.com/v1")!, modelID: "m")
        try await manager.save(provider, replacementCredential: "old")
        provider.baseURL = URL(string: "https://other.example/v1")!
        let saved = try await manager.save(provider, replacementCredential: "new")
        #expect(saved.id != provider.id)
        #expect(await credentials.read(providerID: provider.id) == "old")
        #expect(await credentials.read(providerID: saved.id) == "new")
    }

    @Test func credentialFailureDoesNotSaveNewConfiguration() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let credentials = TestCredentials()
        await credentials.setFail()
        let manager = ProviderManager(store: ProviderStore(file: directory.url.appendingPathComponent("providers.json")), credentials: credentials)
        let provider = ProviderConfiguration(name: "Test", kind: .openAI, baseURL: URL(string: "https://example.com/v1")!, modelID: "m")
        await #expect(throws: (any Error).self) { try await manager.save(provider, replacementCredential: "new") }
        #expect(try await manager.load().isEmpty)
    }
}
