import Foundation
import Testing
@testable import ConfutionCore

struct InstalledModelInspectorTests {
    @Test func acceptsGGUFSymlinkToExtensionlessCacheBlob() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let blob = directory.url.appendingPathComponent("blob-hash")
        try Data([71, 71, 85, 70, 3, 0, 0, 0] + [UInt8](repeating: 0, count: 16)).write(to: blob)
        let link = directory.url.appendingPathComponent("cached.gguf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: blob)
        let model = try await InstalledModelInspector().inspect(link)
        #expect(model.format == .gguf)
        #expect(model.location == blob)
    }

    @Test func rejectsNonregularWeightAssets() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("config.json", "{\"model_type\":\"llama\"}")
        try FileManager.default.createDirectory(at: directory.url.appendingPathComponent("model.safetensors"), withIntermediateDirectories: true)
        await #expect(throws: InstalledModelError.self) { _ = try await InstalledModelInspector().inspect(directory.url) }
    }
    @Test func ggufHeaderDiscoveryDoesNotClaimGeneration() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let file = directory.url.appendingPathComponent("existing.gguf")
        // v3, one tensor, one metadata entry. Header only, not loadable weights.
        try Data([71, 71, 85, 70, 3, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0]).write(to: file)
        let model = try await InstalledModelInspector().inspect(file)
        #expect(model.format == .gguf)
        #expect(model.byteCount == 24)
        #expect(model.ggufVersion == 3)
        #expect(!model.isGenerationVerified)
        #expect(!model.warnings.isEmpty)
        #expect(try Data(contentsOf: file).count == 24)
    }

    @Test func rejectsFakeTruncatedAndUnsupportedGGUF() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        for bytes in [Data("not a model".utf8), Data([71, 71, 85, 70, 3]), Data([71, 71, 85, 70, 99, 0, 0, 0] + [UInt8](repeating: 0, count: 16))] {
            let file = directory.url.appendingPathComponent("fake.gguf")
            try bytes.write(to: file)
            await #expect(throws: InstalledModelError.self) { _ = try await InstalledModelInspector().inspect(file) }
        }
    }

    @Test func identifiesWeightDirectoryAndMissingTokenizer() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("config.json", "{\"model_type\":\"llama\",\"quantization\":{\"bits\":4}}")
        try directory.write("model.safetensors", "synthetic-not-real-weights")
        let model = try await InstalledModelInspector().inspect(directory.url)
        #expect(model.format == .safetensorsDirectory)
        #expect(model.architecture == "llama")
        #expect(model.weightFiles.map(\.lastPathComponent) == ["model.safetensors"])
        #expect(model.missingAssets.contains("tokenizer.json / tokenizer.model"))
        #expect(!model.isGenerationVerified)
        try directory.write("tokenizer.json", "{}")
        let updated = try await InstalledModelInspector().inspect(directory.url)
        #expect(updated.missingAssets.isEmpty)
        #expect(!updated.warnings.isEmpty) // generic HF weights are not necessarily MLX-compatible
    }

    @Test func indexListsMissingShardsAndRejectsTraversal() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("config.json", "{\"model_type\":\"llama\"}")
        try directory.write("model.safetensors.index.json", "{\"weight_map\":{\"a\":\"model-00001.safetensors\",\"b\":\"model-00002.safetensors\"}}")
        try directory.write("model-00001.safetensors", "fixture")
        let model = try await InstalledModelInspector().inspect(directory.url)
        #expect(model.missingAssets.contains("model-00002.safetensors"))
        try directory.write("model.safetensors.index.json", "{\"weight_map\":{\"a\":\"../outside.safetensors\"}}")
        await #expect(throws: InstalledModelError.self) { _ = try await InstalledModelInspector().inspect(directory.url) }
    }

    @Test func limitsMetadataAndHonorsPreCancellation() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("config.json", String(repeating: " ", count: 1_048_577))
        await #expect(throws: InstalledModelError.self) { _ = try await InstalledModelInspector().inspect(directory.url) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await InstalledModelInspector().inspect(directory.url)
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}
