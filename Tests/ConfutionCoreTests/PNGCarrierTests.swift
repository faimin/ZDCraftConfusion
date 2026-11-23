import Foundation
import Testing
@testable import ConfutionCore

struct PNGCarrierTests {
    // One-pixel RGBA PNG with real, checked CRCs; decoding pixel data is not needed.
    private var png: Data {
        var result = Data([137, 80, 78, 71, 13, 10, 26, 10])
        result += chunk("IHDR", Data([0,0,0,1,0,0,0,1,8,6,0,0,0]))
        result += chunk("IDAT", Data([120,156,99,96,0,2,0,0,5,0,1]))
        result += chunk("IEND", Data())
        return result
    }
    private func chunk(_ type: String, _ data: Data) -> Data {
        func be(_ n: UInt32) -> Data { Data([UInt8(n >> 24), UInt8(truncatingIfNeeded: n >> 16), UInt8(truncatingIfNeeded: n >> 8), UInt8(truncatingIfNeeded: n)]) }
        let body = Data(type.utf8) + data
        var crc = UInt32.max
        for byte in body {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xedb88320 : 0) }
        }
        return be(UInt32(data.count)) + body + be(crc ^ UInt32.max)
    }

    @Test func embedsEncryptedPayloadWithoutChangingOriginalChunksAndExtracts() throws {
        let key = StegoContainer.generateKey()
        let payload = Data("private asset".utf8)
        let container = try StegoContainer.seal(payload, key: key)
        let output = try PNGCarrier.embed(container, in: png)
        #expect(output.prefix(png.count - 12) == png.prefix(png.count - 12))
        #expect(output.suffix(12) == png.suffix(12))
        #expect(try PNGCarrier.extract(from: output) == container)
        #expect(try StegoContainer.open(PNGCarrier.extract(from: output), key: key) == payload)
        #expect(try PNGCarrier.capacity(of: png) >= container.count)
        #expect(throws: StegoError.self) { try PNGCarrier.embed(container, in: output) }
        #expect(throws: StegoError.self) { try PNGCarrier.extract(from: png) }
    }

    @Test func rejectsMalformedCRCTruncationTrailingBytesAndCapacityOverflow() throws {
        let container = try StegoContainer.seal(Data(), key: StegoContainer.generateKey())
        var corrupt = png
        corrupt[20] ^= 1
        for data in [Data(), Data(png.prefix(20)), png + Data([0]), corrupt] {
            #expect(throws: StegoError.self) { try PNGCarrier.embed(container, in: data) }
        }
        #expect(throws: StegoError.self) { try PNGCarrier.embed(Data(repeating: 0, count: PNGCarrier.maxContainerBytes + 1), in: png) }
        var damaged = try PNGCarrier.embed(container, in: png)
        damaged[damaged.count - 14] ^= 1
        #expect(throws: StegoError.self) { try PNGCarrier.extract(from: damaged) }
    }

    @Test func chunkLimitReservesRoomForEmbeddedPayload() throws {
        let filler = chunk("teXt", Data())
        var boundary = Data(png.dropLast(12))
        for _ in 0..<9_997 { boundary += filler }
        boundary += png.suffix(12)
        #expect(try PNGCarrier.capacity(of: boundary) == 0)
        #expect(throws: StegoError.self) { try PNGCarrier.embed(Data([1]), in: boundary) }
        var supported = Data(png.dropLast(12))
        for _ in 0..<9_996 { supported += filler }
        supported += png.suffix(12)
        #expect(try PNGCarrier.extract(from: PNGCarrier.embed(Data([1]), in: supported)) == Data([1]))
    }
}
