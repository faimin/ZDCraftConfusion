import Foundation
import Testing
@testable import ConfutionCore

struct JobStoreTests {
    @Test func historyQueryFiltersNormalizesAndSortsDeterministically() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let root = directory.url
        let older = JobRecord(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, projectRoot: root.appendingPathComponent("Project"), toolID: "scan", status: .succeeded, updatedAt: Date(timeIntervalSince1970: 10))
        let newer = JobRecord(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, projectRoot: root.appendingPathComponent("project"), toolID: "SCAN", status: .failed, updatedAt: Date(timeIntervalSince1970: 20))
        try await JobStore(directory: directory.url).save(older)
        try await JobStore(directory: directory.url).save(newer)
        let query = JobHistoryQuery(toolID: " scan ", status: "FAILED", projectLabel: " PROJECT ", limit: 10)
        let result = try await JobStore(directory: directory.url).history(query: query)
        #expect(result.map(\.id) == [newer.id])
    }

    @Test func historyQueryRejectsInvalidLimitsAndBoundsResults() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let store = JobStore(directory: directory.url)
        for index in 0..<3 {
            try await store.save(JobRecord(projectRoot: directory.url, toolID: "tool-\(index)", updatedAt: Date(timeIntervalSince1970: TimeInterval(index))))
        }
        #expect(try await store.history(query: JobHistoryQuery(limit: 2)).count == 2)
        await #expect(throws: (any Error).self) { try await store.history(query: JobHistoryQuery(limit: 0)) }
        await #expect(throws: (any Error).self) { try await store.history(query: JobHistoryQuery(limit: 1001)) }
    }
    @Test func historyRefusesMoreThanOneThousandCandidateRecords() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        for _ in 0..<1001 { try directory.write("\(UUID()).json", "broken") }
        await #expect(throws: (any Error).self) { try await JobStore(directory: directory.url).history() }
    }

    @Test func oversizedAndSymlinkRecordsAreRejectedWithoutReadingTargets() async throws {
        let directory = try TestDirectory(), outside = try TestDirectory()
        defer { directory.remove(); outside.remove() }
        let record = JobRecord(projectRoot: directory.url, toolID: "scan")
        let targetStore = JobStore(directory: outside.url)
        try await targetStore.save(record)
        let target = outside.url.appendingPathComponent("\(record.id).json")
        let link = directory.url.appendingPathComponent("\(record.id).json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let store = JobStore(directory: directory.url)
        await #expect(throws: (any Error).self) { try await store.load(id: record.id) }
        let original = try Data(contentsOf: target)
        await #expect(throws: (any Error).self) { try await store.save(record) }
        #expect(try Data(contentsOf: target) == original)
        try FileManager.default.removeItem(at: link)
        let large = JobRecord(projectRoot: directory.url, toolID: String(repeating: "x", count: 1_048_577))
        let encoder = JSONEncoder()
        // A syntactically valid oversized envelope catches unbounded decoders.
        struct Envelope: Encodable { let schemaVersion = 1; let record: JobRecord }
        try encoder.encode(Envelope(record: large)).write(to: directory.url.appendingPathComponent("\(large.id).json"))
        await #expect(throws: (any Error).self) { try await store.load(id: large.id) }
    }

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
