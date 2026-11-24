import Foundation
import Testing
@testable import ConfutionCore

struct ProjectPreferencesTests {
    @Test func bookmarksAndScanOptionsRoundTripWithoutImplicitScanning() async throws {
        let directory = try TestDirectory(), project = try TestDirectory()
        defer { directory.remove(); project.remove() }
        let store = ProjectPreferencesStore(file: directory.url.appendingPathComponent("preferences.json"))
        var options = ScanOptions(); options.excludedDirectoryNames.insert("Private")
        try await store.save(options: options, project: project.url)
        let saved = try #require(try await store.load())
        #expect(saved.options == options)
        #expect(try saved.resolveProject()?.standardizedFileURL == project.url.standardizedFileURL)
        try await store.save(options: options, project: nil)
        #expect(try await store.load()?.resolveProject() == nil)
    }

    @Test func invalidOrFutureSettingsAreNotOverwritten() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let file = try directory.write("preferences.json", "{\"schemaVersion\":999}")
        let store = ProjectPreferencesStore(file: file)
        await #expect(throws: (any Error).self) { try await store.save(options: .init(), project: nil) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "{\"schemaVersion\":999}")
    }
}
