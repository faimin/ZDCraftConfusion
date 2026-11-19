import Foundation
import Testing
@testable import ConfutionCore

struct JobStoreTests {
    @Test func historySurvivesRestartAndIsolatesBrokenRecords() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let first = JobRecord(projectRoot: directory.url, toolID: "scan", status: .succeeded, updatedAt: Date(timeIntervalSince1970: 10))
        let second = JobRecord(projectRoot: directory.url, toolID: "scan", status: .cancelled, updatedAt: Date(timeIntervalSince1970: 20))
        let store = JobStore(directory: directory.url)
        try await store.save(first)
        try await store.save(second)
        try directory.write("\(UUID()).json", "broken")
        let reopened = JobStore(directory: directory.url)
        let history = try await reopened.history()
        #expect(history.map(\.id) == [second.id, first.id])
        #expect(await reopened.diagnostics.count == 1)
    }
    @Test func saveRejectsCorruptAndFutureRecords() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        for content in ["broken json", "{\"schemaVersion\":999}"] {
            let record = JobRecord(projectRoot: directory.url, toolID: "scan")
            let file = try directory.write("\(record.id).json", content)
            let original = try Data(contentsOf: file)
            await #expect(throws: (any Error).self) {
                try await JobStore(directory: directory.url).save(record)
            }
            #expect(try Data(contentsOf: file) == original)
        }
    }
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
