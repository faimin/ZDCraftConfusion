import Foundation
import Testing
@testable import ConfutionCore

struct LocalModelConfigurationTests {
    @Test func savesAndResolvesSelectedPathsWithoutLoadingOrLaunching() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let model = try directory.write("fixture.gguf", "synthetic")
        let runtime = try directory.write("runtime", "synthetic")
        let store = LocalModelStore(file: directory.url.appendingPathComponent("settings/models.json"))
        let configuration = try LocalModelConfiguration(name: "Existing GGUF", model: model, executable: runtime)
        try await store.save([configuration])
        let loaded = try await store.load()
        #expect(loaded.count == 1)
        let resolved = try #require(loaded.first).resolve()
        #expect(resolved.model.lastPathComponent == "fixture.gguf")
        #expect(resolved.executable.lastPathComponent == "runtime")
        #expect(try Data(contentsOf: model) == Data("synthetic".utf8))
    }

    @Test func rejectsCorruptStoreWithoutOverwritingAndRejectsDuplicates() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let file = try directory.write("models.json", "{broken")
        let store = LocalModelStore(file: file)
        await #expect(throws: (any Error).self) { _ = try await store.load() }
        #expect(try String(contentsOf: file, encoding: .utf8) == "{broken")
        let model = try directory.write("fixture.gguf", "fixture")
        let runtime = try directory.write("runtime", "fixture")
        let item = try LocalModelConfiguration(name: "fixture", model: model, executable: runtime)
        await #expect(throws: (any Error).self) { try await store.save([item]) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "{broken")
        let fresh = LocalModelStore(file: directory.url.appendingPathComponent("fresh.json"))
        await #expect(throws: (any Error).self) { try await fresh.save([item, item]) }
        #expect(throws: (any Error).self) { _ = try LocalModelConfiguration(name: " ", model: model, executable: runtime) }
    }

    @Test func decodedInvalidFieldsCannotBeLoadedOrOverwritten() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let model = try directory.write("fixture.gguf", "fixture")
        let runtime = try directory.write("runtime", "fixture")
        let item = try LocalModelConfiguration(name: "fixture", model: model, executable: runtime)
        let file = directory.url.appendingPathComponent("models.json")
        let store = LocalModelStore(file: file)
        try await store.save([item])
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var models = try #require(object["models"] as? [[String: Any]])
        models[0]["name"] = " "
        models[0]["modelBookmark"] = ""
        object["models"] = models
        let damaged = try JSONSerialization.data(withJSONObject: object)
        try damaged.write(to: file)
        await #expect(throws: (any Error).self) { _ = try await store.load() }
        await #expect(throws: (any Error).self) { try await store.save([item]) }
        #expect(try Data(contentsOf: file) == damaged)
    }
}
