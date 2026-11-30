import Foundation
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import ConfutionCore

struct JPEGCarrierTests {
    /// Real baseline JPEG from ImageIO, so decoder acceptance is checked, not only structure.
    private func jpeg(width: Int = 8, height: Int = 8) throws -> Data {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) { pixels[i * 4] = UInt8(i * 7 % 256); pixels[i * 4 + 1] = UInt8(i * 13 % 256); pixels[i * 4 + 3] = 255 }
        let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
        let image = try #require(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func decodedPixels(_ data: Data) throws -> Data {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return try #require(image.dataProvider?.data) as Data
    }

    @Test func embedsMultiSegmentContainerAfterLeadingAppSegmentsAndKeepsImageBytes() throws {
        let original = try jpeg()
        #expect(StegoCarrier.format(of: original) == .jpeg)
        let key = StegoContainer.generateKey()
        let payload = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let container = try StegoContainer.seal(payload, key: key)
        #expect(try StegoCarrier.capacity(of: original) >= container.count)
        let output = try StegoCarrier.embed(container, in: original)
        #expect(try StegoCarrier.extract(from: output) == container)
        #expect(try StegoContainer.open(StegoCarrier.extract(from: output), key: key) == payload)
        #expect(try decodedPixels(output) == decodedPixels(original))
        // Inserted segments only: the original is a byte-exact prefix + suffix of the output.
        let inserted = output.count - original.count
        let point = try #require((0...original.count).first { output.prefix($0) == original.prefix($0) && output.suffix(original.count - $0) == original.suffix(original.count - $0) })
        #expect(original[3] == 0xE0 || original[3] == 0xE1)
        let leadingApp = 2 + 2 + (Int(original[4]) << 8 | Int(original[5]))
        #expect(point >= leadingApp)
        #expect(inserted > container.count)
        #expect(output.subdata(in: point..<point + 2) == Data([0xFF, 0xEB]))
        #expect(throws: StegoError.duplicatePayload) { try StegoCarrier.embed(container, in: output) }
        #expect(try StegoCarrier.capacity(of: output) == 0)
    }

    @Test func malformedOrTamperedJPEGCarriersAreRefused() throws {
        let original = try jpeg()
        #expect(throws: StegoError.missingPayload) { try StegoCarrier.extract(from: original) }
        #expect(throws: StegoError.invalidCarrier) { try StegoCarrier.extract(from: original.dropLast(2)) }
        #expect(throws: StegoError.invalidCarrier) { try StegoCarrier.embed(Data([1]), in: Data([0xFF, 0xD8, 0xFF, 0xD9])) }
        #expect(throws: StegoError.invalidCarrier) { try StegoCarrier.capacity(of: Data("GIF89a".utf8)) }
        let container = try StegoContainer.seal(Data(repeating: 7, count: 100_000), key: StegoContainer.generateKey())
        var output = try StegoCarrier.embed(container, in: original)
        let first = try #require(output.firstRange(of: Data("CFST\u{0}".utf8)))
        // Rewrite the first segment's index from 0 to 1: indices are no longer exactly 0..<count.
        output[first.upperBound + 1] = 1
        #expect(throws: StegoError.invalidCarrier) { try StegoCarrier.extract(from: output) }
        #expect(throws: StegoError.sizeLimit) {
            try StegoCarrier.embed(Data(count: StegoCarrier.maxContainerBytes + 1), in: original)
        }
    }

    @Test func shardsMayMixPNGAndJPEGCarriersThroughLoader() throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        var png = Data([137, 80, 78, 71, 13, 10, 26, 10])
        func chunk(_ type: String, _ data: Data) -> Data {
            func be(_ n: UInt32) -> Data { Data([UInt8(n >> 24), UInt8(truncatingIfNeeded: n >> 16), UInt8(truncatingIfNeeded: n >> 8), UInt8(truncatingIfNeeded: n)]) }
            let body = Data(type.utf8) + data
            var crc = UInt32.max
            for byte in body { crc ^= UInt32(byte); for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xedb88320 : 0) } }
            return be(UInt32(data.count)) + body + be(crc ^ UInt32.max)
        }
        png += chunk("IHDR", Data([0,0,0,1,0,0,0,1,8,6,0,0,0])) + chunk("IDAT", Data([120,156,99,96,0,2,0,0,5,0,1])) + chunk("IEND", Data())
        let key = StegoContainer.generateKey()
        let payload = Data("mixed carriers".utf8)
        let outputs = try StegoShard.embed(payload, key: key, carriers: [png, try jpeg()])
        #expect(StegoCarrier.format(of: outputs[0]) == .png)
        #expect(StegoCarrier.format(of: outputs[1]) == .jpeg)
        let a = try directory.write("a.png", ""), b = try directory.write("b.jpg", "")
        try outputs[0].write(to: a)
        try outputs[1].write(to: b)
        #expect(try StegoResourceLoader.loadShards(from: [a, b], key: key) == payload)
        let single = try directory.write("c.jpeg", "")
        try StegoCarrier.embed(StegoContainer.seal(payload, key: key), in: try jpeg()).write(to: single)
        #expect(try StegoResourceLoader.load(from: single, key: key) == payload)
    }

    @Test func jpegResourceApplicationRequiresMatchingExtensionAndRestores() async throws {
        let dir = try TestDirectory()
        defer { dir.remove() }
        let root = dir.url.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let original = try jpeg()
        try original.write(to: root.appendingPathComponent("photo.jpg"))
        try original.write(to: root.appendingPathComponent("misnamed.png"))
        let store = ChangeStore(storageDirectory: dir.url.appendingPathComponent("backup"))
        let gate = StegoApplication(store: store)
        let key = StegoContainer.generateKey()
        let output = try StegoCarrier.embed(StegoContainer.seal(Data("asset".utf8), key: key), in: original)
        await #expect(throws: StegoError.invalidCarrier) {
            _ = try await gate.prepare(root: root, replacements: [.init(relativePath: "misnamed.png",
                expectedOriginalSHA256: FileDigest.sha256(original), replacement: output)])
        }
        let approval = try await gate.prepare(root: root, replacements: [.init(relativePath: "photo.jpg",
            expectedOriginalSHA256: FileDigest.sha256(original), replacement: output)])
        #expect(try Data(contentsOf: root.appendingPathComponent("photo.jpg")) == original)
        let transaction = try await gate.confirm(id: approval.id)
        #expect(try StegoResourceLoader.load(from: root.appendingPathComponent("photo.jpg"), key: key) == Data("asset".utf8))
        try await store.restore(transactionID: transaction)
        #expect(try Data(contentsOf: root.appendingPathComponent("photo.jpg")) == original)
    }
}
