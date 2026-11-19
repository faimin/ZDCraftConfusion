import Foundation
import Testing
@testable import ConfutionCore

struct JobStoreTests {
    @Test func roundTripPreservesStatus() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let record = JobRecord(projectRoot: directory.url, toolID: "scan", status: .cancelled)
        try await JobStore(directory: directory.url).save(record)
        let loaded = try await JobStore(directory: directory.url).load(id: record.id)
        #expect(loaded == record)
    }

    @Test func unsupportedSchemaPreservesOriginal() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let id = UUID()
        let file = try directory.write("\(id).json", "{\"schemaVersion\":999}")
        let original = try Data(contentsOf: file)
        await #expect(throws: (any Error).self) {
            _ = try await JobStore(directory: directory.url).load(id: id)
        }
        #expect(try Data(contentsOf: file) == original)
    }

    @Test func corruptJSONIsNotOverwritten() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let id = UUID()
        let file = try directory.write("\(id).json", "broken json")
        await #expect(throws: (any Error).self) {
            _ = try await JobStore(directory: directory.url).load(id: id)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "broken json")
    }
}
