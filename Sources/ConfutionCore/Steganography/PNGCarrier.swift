import Foundation

/// Lossless PNG ancillary-chunk storage, not pixel-LSB concealment. Existing
/// image chunks are byte-preserved. Optimizers may strip the private chunk.
public enum PNGCarrier {
    public static let maxCarrierBytes = 32 * 1024 * 1024
    public static let maxContainerBytes = StegoContainer.maxPayloadBytes + 43
    private static let signature = Data([137, 80, 78, 71, 13, 10, 26, 10])
    private static let payloadType = Data("cfSt".utf8)

    private struct Chunk {
        let type: Data
        let offset: Int
        let bytes: Data
    }

    public static func capacity(of png: Data) throws -> Int {
        let chunks = try parse(png)
        guard chunks.count < 10_000, !chunks.contains(where: { $0.type == payloadType }) else { return 0 }
        return max(0, min(maxContainerBytes, maxCarrierBytes - png.count - 12))
    }

    public static func embed(_ container: Data, in png: Data) throws -> Data {
        let chunks = try parse(png)
        guard !chunks.contains(where: { $0.type == payloadType }) else { throw StegoError.duplicatePayload }
        guard chunks.count < 10_000 else { throw StegoError.sizeLimit }
        guard container.count <= maxContainerBytes, png.count + container.count + 12 <= maxCarrierBytes else { throw StegoError.sizeLimit }
        let end = chunks.last!.offset
        let body = payloadType + container
        return png.prefix(end) + bigEndian(UInt32(container.count)) + body + bigEndian(crc32(body)) + png.suffix(from: end)
    }

    public static func extract(from png: Data) throws -> Data {
        let payloads = try parse(png).filter { $0.type == payloadType }
        guard payloads.count <= 1 else { throw StegoError.duplicatePayload }
        guard let payload = payloads.first else { throw StegoError.missingPayload }
        guard payload.bytes.count <= maxContainerBytes else { throw StegoError.sizeLimit }
        return payload.bytes
    }

    private static func parse(_ input: Data) throws -> [Chunk] {
        let png = Data(input)
        guard png.count <= maxCarrierBytes, png.prefix(8) == signature else { throw StegoError.invalidCarrier }
        var chunks: [Chunk] = []
        var cursor = 8
        var sawData = false
        while cursor < png.count {
            guard chunks.count < 10_000, png.count - cursor >= 12 else { throw StegoError.invalidCarrier }
            let length = Int(readUInt32(png, at: cursor))
            guard length <= png.count - cursor - 12 else { throw StegoError.invalidCarrier }
            let type = png.subdata(in: cursor + 4..<cursor + 8)
            guard type.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }),
                  (65...90).contains(type[type.startIndex + 2]) else { throw StegoError.invalidCarrier }
            let bytes = png.subdata(in: cursor + 8..<cursor + 8 + length)
            guard crc32(type + bytes) == readUInt32(png, at: cursor + 8 + length) else { throw StegoError.invalidCarrier }
            if chunks.isEmpty {
                guard type == Data("IHDR".utf8), length == 13,
                      readUInt32(bytes, at: 0) > 0, readUInt32(bytes, at: 4) > 0 else { throw StegoError.invalidCarrier }
            } else if type == Data("IHDR".utf8) { throw StegoError.invalidCarrier }
            // Reject unknown critical chunks; do not reinterpret image semantics.
            if type.first! < 97, !["IHDR", "PLTE", "IDAT", "IEND"].contains(String(decoding: type, as: UTF8.self)) {
                throw StegoError.invalidCarrier
            }
            if type == Data("IDAT".utf8) { sawData = true }
            chunks.append(Chunk(type: type, offset: cursor, bytes: bytes))
            cursor += length + 12
            if type == Data("IEND".utf8) {
                guard length == 0, sawData, cursor == png.count else { throw StegoError.invalidCarrier }
                return chunks
            }
        }
        throw StegoError.invalidCarrier
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        data[offset..<offset + 4].reduce(0) { ($0 << 8) | UInt32($1) }
    }
    private static func bigEndian(_ n: UInt32) -> Data {
        Data([UInt8(n >> 24), UInt8(truncatingIfNeeded: n >> 16), UInt8(truncatingIfNeeded: n >> 8), UInt8(truncatingIfNeeded: n)])
    }
    private static func crc32(_ data: Data) -> UInt32 {
        var crc = UInt32.max
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xedb88320 : 0) }
        }
        return crc ^ UInt32.max
    }
}
