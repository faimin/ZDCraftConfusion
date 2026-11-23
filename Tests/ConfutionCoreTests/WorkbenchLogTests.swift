import Foundation
import Testing
@testable import ConfutionCore

struct WorkbenchLogTests {
    @Test func fixedEventsFilterAndExportWithoutProjectNamesOrCredentials() throws {
        var log = WorkbenchLog()
        log.append(.ready)
        log.append(.scanSucceeded)
        log.append(.scanFailed)
        log.append(.restored)
        #expect(log.filtered(level: .error).map(\.event) == [.scanFailed])
        #expect(log.filtered(query: "扫描").count == 2)
        let data = try log.export(level: .error)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("scanFailed"))
        #expect(!text.contains("scanSucceeded"))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["schemaVersion"] as? Int == 1)
        #expect((object["entries"] as? [[String: Any]])?.count == 1)
    }

    @Test func bufferAndQueryAreBoundedAndClearDropsEntries() throws {
        var log = WorkbenchLog()
        for _ in 0..<250 { log.append(.scanSucceeded) }
        #expect(log.entries.count == 200)
        #expect(Set(log.entries.map(\.id)).count == 200)
        #expect(log.filtered(query: String(repeating: "x", count: 10_000)).isEmpty)
        log.clear()
        #expect(log.entries.isEmpty)
        #expect(try JSONSerialization.jsonObject(with: log.export()) is [String: Any])
    }
}
