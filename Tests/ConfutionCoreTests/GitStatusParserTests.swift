import Foundation
import Testing
@testable import ConfutionCore

struct GitStatusParserTests {
    @Test func preservesSpecialPathsAndRenameOrdering() throws {
        let data = Data(" M 空 格\n名.swift\0R  new\tname.swift\0old name.swift\0?? new.dart\0 D deleted.m\0UU conflict.h\0".utf8)
        let entries = try GitStatusParser.parsePorcelainV1(data)
        #expect(entries.map(\.path) == ["空 格\n名.swift", "new\tname.swift", "new.dart", "deleted.m", "conflict.h"])
        #expect(entries[1].originalPath == "old name.swift")
        #expect(entries[0].indexStatus == " ")
        #expect(entries[0].worktreeStatus == "M")
        #expect(entries[4].isConflicted)
        #expect(entries[3].isDeleted)
    }

    @Test func rejectsTruncatedInvalidAndUnboundedRecords() throws {
        for bytes in [Data(" M missing-terminator".utf8), Data("R  new\0".utf8), Data("ZZ bad\0".utf8), Data([32, 77, 32, 255, 0]), Data(" M \0".utf8)] {
            #expect(throws: (any Error).self) { _ = try GitStatusParser.parsePorcelainV1(bytes) }
        }
        #expect(try GitStatusParser.parsePorcelainV1(Data()).isEmpty)
        #expect(throws: (any Error).self) { _ = try GitStatusParser.parsePorcelainV1(Data(" M a\0 M b\0".utf8), maxEntries: 1) }
    }
}
