import Foundation
import Testing
@testable import ConfutionCore

struct StegoResourceLoaderTests {
    @Test func readsBoundedPNGAndAuthenticatesBeforeReturningPlaintext() throws {
        let dir = try TestDirectory()
        defer { dir.remove() }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=")!
        let key = StegoContainer.generateKey()
        let payload = Data("loader fixture".utf8)
        let carrier = try PNGCarrier.embed(StegoContainer.seal(payload, key: key), in: png)
        let url = dir.url.appendingPathComponent("resource.png")
        try carrier.write(to: url)
        #expect(try StegoResourceLoader.load(from: url, key: key) == payload)
        #expect(throws: (any Error).self) { try StegoResourceLoader.load(from: url, key: StegoContainer.generateKey()) }
        let link = dir.url.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        #expect(throws: (any Error).self) { try StegoResourceLoader.load(from: link, key: key) }
        #expect(throws: (any Error).self) { try StegoResourceLoader.load(from: dir.url, key: key) }
        let fifo = dir.url.appendingPathComponent("pipe")
        #expect(mkfifo(fifo.path, 0o600) == 0)
        #expect(throws: StegoError.self) { try StegoResourceLoader.readRegularFile(from: fifo, maxBytes: 1024) }
    }
}
