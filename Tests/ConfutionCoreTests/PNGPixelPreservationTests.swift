import Foundation
import Testing
import ImageIO
import CoreGraphics
@testable import ConfutionCore

struct PNGPixelPreservationTests {
    private func pixels(_ png: Data) throws -> Data {
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return Data(bytes)
    }

    @Test func imageIOStillDecodesIdenticalPixelsWithSingleOrShardedPayload() throws {
        let input = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=")!
        let expected = try pixels(input)
        let key = StegoContainer.generateKey()
        let single = try PNGCarrier.embed(StegoContainer.seal(Data("image fixture".utf8), key: key), in: input)
        #expect(try pixels(single) == expected)
        for output in try StegoShard.embed(Data("sharded fixture".utf8), key: key, carriers: [input, input]) {
            #expect(try pixels(output) == expected)
        }
    }
}
