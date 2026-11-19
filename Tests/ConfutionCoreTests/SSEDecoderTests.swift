import Foundation
import Testing
@testable import ConfutionCore

struct SSEDecoderTests {
    @Test func decodesBytewiseUnicodeAndCRLF() throws {
        var decoder = SSEDecoder()
        var events: [SSEEvent] = []
        for byte in Data("event: delta\r\ndata: 你好\r\n\r\n".utf8) {
            events += try decoder.append(Data([byte]))
        }
        events += try decoder.finish()
        #expect(events == [SSEEvent(event: "delta", data: "你好")])
    }

    @Test func joinsDataAndIgnoresComments() throws {
        var decoder = SSEDecoder()
        let events = try decoder.append(Data(": ping\nid: ignored\ndata: one\ndata: two\n\nevent: empty\n\n".utf8))
        #expect(events == [SSEEvent(event: nil, data: "one\ntwo")])
    }

    @Test func flushesFinalEventAndAcceptsCR() throws {
        var decoder = SSEDecoder()
        let events = try decoder.append(Data("data: first\r\rdata: last".utf8))
        #expect(events == [SSEEvent(event: nil, data: "first")])
        #expect(try decoder.finish() == [SSEEvent(event: nil, data: "last")])
    }

    @Test func rejectsUnterminatedOversizedInput() throws {
        var decoder = SSEDecoder(maxEventBytes: 16)
        #expect(throws: (any Error).self) { _ = try decoder.append(Data(repeating: 65, count: 17)) }
    }

    @Test func rejectsOversizedMultilineEvent() throws {
        var decoder = SSEDecoder(maxEventBytes: 16)
        #expect(throws: (any Error).self) {
            _ = try decoder.append(Data("data: 123456789\ndata: 123456789\n\n".utf8))
        }
    }

    @Test func rejectsInvalidUTF8() throws {
        var decoder = SSEDecoder()
        #expect(throws: (any Error).self) { _ = try decoder.append(Data([0xff, 0x0a])) }
    }
}
