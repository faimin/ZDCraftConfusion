import Foundation

/// Lossless JPEG application-segment (APP11) storage, not DCT-coefficient concealment.
/// Segments are inserted after any leading APP0/APP1 (JFIF/Exif) run; every original byte is
/// preserved in order and entropy-coded image data is untouched. Metadata strippers and
/// re-encoders may remove the segments, and their presence is detectable.
public enum JPEGCarrier {
    public static let maxCarrierBytes = PNGCarrier.maxCarrierBytes
    public static let maxContainerBytes = PNGCarrier.maxContainerBytes
    private static let identifier = Data("CFST\u{0}".utf8)
    /// Per-segment container bytes: 65535 length field minus length(2), identifier(5), index(2), count(2).
    static let segmentPayloadBytes = 65_524
    /// Marker(2) + length(2) + identifier(5) + index(2) + count(2).
    static let segmentOverhead = 13

    private struct Segment {
        let marker: UInt8
        let offset: Int
        let end: Int
        let payload: Data
    }

    public static func capacity(of jpeg: Data) throws -> Int {
        let jpeg = Data(jpeg)
        let segments = try parse(jpeg)
        guard !segments.contains(where: isPayload) else { return 0 }
        let available = maxCarrierBytes - jpeg.count
        guard available > segmentOverhead else { return 0 }
        let count = (available + segmentPayloadBytes + segmentOverhead - 1) / (segmentPayloadBytes + segmentOverhead)
        return max(0, min(maxContainerBytes, available - count * segmentOverhead))
    }

    public static func embed(_ container: Data, in jpeg: Data) throws -> Data {
        let jpeg = Data(jpeg), container = Data(container)
        let segments = try parse(jpeg)
        guard !segments.contains(where: isPayload) else { throw StegoError.duplicatePayload }
        guard !container.isEmpty, container.count <= maxContainerBytes else { throw StegoError.sizeLimit }
        let count = (container.count + segmentPayloadBytes - 1) / segmentPayloadBytes
        guard count <= Int(UInt16.max), jpeg.count + container.count + count * segmentOverhead <= maxCarrierBytes else {
            throw StegoError.sizeLimit
        }
        var insertion = 2
        for segment in segments {
            guard segment.offset == insertion, segment.marker == 0xE0 || segment.marker == 0xE1 else { break }
            insertion = segment.end
        }
        var inserted = Data()
        inserted.reserveCapacity(container.count + count * segmentOverhead)
        for index in 0..<count {
            let piece = container[(index * segmentPayloadBytes)..<min(container.count, (index + 1) * segmentPayloadBytes)]
            inserted += [0xFF, 0xEB]
            inserted += be16(2 + identifier.count + 4 + piece.count)
            inserted += identifier
            inserted += be16(index)
            inserted += be16(count)
            inserted += piece
        }
        return jpeg.prefix(insertion) + inserted + jpeg.suffix(from: insertion)
    }

    public static func extract(from jpeg: Data) throws -> Data {
        let payloads = try parse(Data(jpeg)).filter(isPayload)
        guard !payloads.isEmpty else { throw StegoError.missingPayload }
        var result = Data()
        for (position, segment) in payloads.enumerated() {
            let header = identifier.count + 4
            guard segment.payload.count > header,
                  readUInt16(segment.payload, at: identifier.count) == position,
                  readUInt16(segment.payload, at: identifier.count + 2) == payloads.count else { throw StegoError.invalidCarrier }
            result += segment.payload.dropFirst(header)
            guard result.count <= maxContainerBytes else { throw StegoError.sizeLimit }
        }
        return result
    }

    private static func isPayload(_ segment: Segment) -> Bool {
        segment.marker == 0xEB && segment.payload.prefix(identifier.count) == identifier
    }

    /// Header segments from SOI through the first SOS. Requires a frame header before SOS and
    /// a final EOI; entropy-coded data is not interpreted. Standalone markers before SOS refuse.
    private static func parse(_ jpeg: Data) throws -> [Segment] {
        guard jpeg.count <= maxCarrierBytes, jpeg.count >= 4, jpeg[0] == 0xFF, jpeg[1] == 0xD8,
              jpeg[jpeg.count - 2] == 0xFF, jpeg[jpeg.count - 1] == 0xD9 else { throw StegoError.invalidCarrier }
        var segments: [Segment] = []
        var cursor = 2
        var sawFrame = false
        while cursor < jpeg.count - 2 {
            guard segments.count < 70_000, jpeg[cursor] == 0xFF else { throw StegoError.invalidCarrier }
            var markerIndex = cursor + 1
            while markerIndex < jpeg.count - 2, jpeg[markerIndex] == 0xFF { markerIndex += 1 }
            let marker = jpeg[markerIndex]
            guard marker != 0x00, marker != 0x01, marker != 0xD8, marker != 0xD9, !(0xD0...0xD7).contains(marker),
                  markerIndex + 2 < jpeg.count - 2 else { throw StegoError.invalidCarrier }
            let length = readUInt16(jpeg, at: markerIndex + 1)
            let end = markerIndex + 1 + length
            guard length >= 2, end <= jpeg.count - 2 else { throw StegoError.invalidCarrier }
            if (0xC0...0xCF).contains(marker), ![0xC4, 0xC8, 0xCC].contains(marker) { sawFrame = true }
            segments.append(Segment(marker: marker, offset: cursor, end: end, payload: jpeg.subdata(in: (markerIndex + 3)..<end)))
            cursor = end
            if marker == 0xDA {
                guard sawFrame else { throw StegoError.invalidCarrier }
                return segments
            }
        }
        throw StegoError.invalidCarrier
    }

    private static func readUInt16(_ data: Data, at offset: Int) -> Int {
        let start = data.startIndex + offset
        return Int(data[start]) << 8 | Int(data[start + 1])
    }
    private static func be16(_ value: Int) -> Data { Data([UInt8(value >> 8), UInt8(truncatingIfNeeded: value)]) }
}

/// Format dispatch for the supported carriers. Each carrier keeps its own structural checks.
public enum StegoCarrier {
    public enum Format: Sendable, Equatable { case png, jpeg }
    public static let maxCarrierBytes = PNGCarrier.maxCarrierBytes
    public static let maxContainerBytes = PNGCarrier.maxContainerBytes

    public static func format(of data: Data) -> Format? {
        let data = Data(data.prefix(8))
        if data == Data([137, 80, 78, 71, 13, 10, 26, 10]) { return .png }
        if data.count >= 3, data.prefix(3) == Data([0xFF, 0xD8, 0xFF]) { return .jpeg }
        return nil
    }

    /// Resource path extension accepted for in-project replacement of each format.
    public static func format(forPathExtension pathExtension: String) -> Format? {
        switch pathExtension.lowercased() {
        case "png": .png
        case "jpg", "jpeg": .jpeg
        default: nil
        }
    }

    /// Upper bound on bytes added when embedding a container of this size in any format.
    public static func maxOverhead(forContainerBytes count: Int) -> Int {
        max(12, JPEGCarrier.segmentOverhead * (count / JPEGCarrier.segmentPayloadBytes + 1))
    }

    public static func capacity(of carrier: Data) throws -> Int {
        switch format(of: carrier) {
        case .png: try PNGCarrier.capacity(of: carrier)
        case .jpeg: try JPEGCarrier.capacity(of: carrier)
        case nil: throw StegoError.invalidCarrier
        }
    }

    public static func embed(_ container: Data, in carrier: Data) throws -> Data {
        switch format(of: carrier) {
        case .png: try PNGCarrier.embed(container, in: carrier)
        case .jpeg: try JPEGCarrier.embed(container, in: carrier)
        case nil: throw StegoError.invalidCarrier
        }
    }

    public static func extract(from carrier: Data) throws -> Data {
        switch format(of: carrier) {
        case .png: try PNGCarrier.extract(from: carrier)
        case .jpeg: try JPEGCarrier.extract(from: carrier)
        case nil: throw StegoError.invalidCarrier
        }
    }
}
