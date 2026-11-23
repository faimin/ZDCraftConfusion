import Foundation
import Testing
@testable import ConfutionCore

struct ScanSettingsTests {
    @Test func versionedSettingsRoundTripAndRejectMalformedOrUnboundedInput() throws {
        var options = ScanOptions()
        options.extensions = ["swift"]
        options.excludedDirectoryNames.insert("Generated")
        options.maxFiles = 42
        let settings = ScanSettings(options: options)
        let data = try settings.exportData()
        let restored = try ScanSettings.importData(data)
        #expect(restored.options == options)
        var future = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        future["schemaVersion"] = 2
        #expect(throws: ProviderError.self) { try ScanSettings.importData(JSONSerialization.data(withJSONObject: future)) }
        #expect(throws: (any Error).self) { try ScanSettings.importData(Data("{\"schemaVersion\":99}".utf8)) }
        #expect(throws: (any Error).self) { try ScanSettings.importData(Data(repeating: 32, count: 65_537)) }
        for name in ["../escape", "a/b", "", ".", ".."] {
            options.excludedDirectoryNames = [name]
            #expect(throws: (any Error).self) { try ScanSettings(options: options).exportData() }
        }
        options = .init()
        options.maxFiles = 20_001
        #expect(throws: (any Error).self) { try ScanSettings(options: options).exportData() }
        options = .init()
        options.extensions = [".swift"]
        #expect(throws: (any Error).self) { try ScanSettings(options: options).exportData() }
    }

    @Test @MainActor func sessionUsesExplicitSettingsAndExcludedFilesNeverEnterSnapshot() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Generated"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("struct A {}".utf8).write(to: root.appendingPathComponent("A.swift"))
        try Data("class B {}".utf8).write(to: root.appendingPathComponent("B.dart"))
        try Data("struct G {}".utf8).write(to: root.appendingPathComponent("Generated/G.swift"))
        var options = ScanOptions()
        options.extensions = ["swift"]
        options.excludedDirectoryNames.insert("Generated")
        let session = WorkbenchSession()
        #expect(await session.scan(root: root, options: options) == .succeeded)
        #expect(session.snapshot?.files.map(\.relativePath) == ["A.swift"])
        options.maxFiles = 0
        #expect(await session.scan(root: root, options: options) == .failed)
        #expect(session.snapshot == nil)
    }
}
