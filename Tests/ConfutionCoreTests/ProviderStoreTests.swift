import Foundation
import Testing
@testable import ConfutionCore

struct ProviderStoreTests {
    @Test func persistsConfigurationWithoutCredentials() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let file = directory.url.appendingPathComponent("providers.json")
        let provider = ProviderConfiguration(name: "Local", kind: .ollama, baseURL: URL(string: "http://127.0.0.1:11434")!, modelID: "local-model")
        let store = ProviderStore(file: file)
        #expect(try await store.load().isEmpty)
        try await store.save([provider])
        #expect(try await ProviderStore(file: file).load() == [provider])
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(json["schemaVersion"] as? Int == 1)
        let entries = try #require(json["providers"] as? [[String: Any]])
        #expect(Set(entries[0].keys) == ["id", "name", "kind", "baseURL", "modelID"])
    }

    @Test func refusesToOverwriteDamagedOrFutureFiles() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        for content in ["broken", "{\"schemaVersion\":999,\"providers\":[]}"] {
            let file = try directory.write("providers.json", content)
            let store = ProviderStore(file: file)
            await #expect(throws: (any Error).self) { try await store.save([]) }
            #expect(try String(contentsOf: file, encoding: .utf8) == content)
        }
    }

    @Test func rejectsUnsafeEndpoints() throws {
        for endpoint in ["http://example.com", "https://user:password@example.com", "https://example.com?key=secret", "https://example.com#secret", "file:///tmp", "http://127.0.0.1.example.com"] {
            let provider = ProviderConfiguration(name: "Test", kind: .openAI, baseURL: URL(string: endpoint)!, modelID: "m")
            #expect(throws: (any Error).self) { try provider.validate() }
        }
        for endpoint in ["http://localhost:1234/v1", "http://127.0.0.1:11434", "http://[::1]:1234", "https://example.com/v1"] {
            try ProviderConfiguration(name: "Test", kind: .openAI, baseURL: URL(string: endpoint)!, modelID: "m").validate()
        }
    }

    @Test func rejectsDuplicateIDsBeforeWriting() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let file = directory.url.appendingPathComponent("providers.json")
        let provider = ProviderConfiguration(name: "Test", kind: .openAI, baseURL: URL(string: "https://example.com/v1")!, modelID: "m")
        await #expect(throws: (any Error).self) { try await ProviderStore(file: file).save([provider, provider]) }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}
