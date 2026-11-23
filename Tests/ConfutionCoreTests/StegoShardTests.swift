import Foundation
import Testing
@testable import ConfutionCore

struct StegoShardTests {
    @Test func splitAcceptsNonzeroIndexedDataSlice() throws {
        let data = Data(repeating: 42, count: 100)
        let slice = data.dropFirst(10)
        #expect(slice.startIndex != 0)
        #expect(try StegoShard.join(StegoShard.split(slice, count: 3)) == Data(slice))
    }
    @Test func shuffledShardsReassembleAndAuthenticate() throws {
        let key = StegoContainer.generateKey()
        let payload = Data("sharded resource".utf8)
        let container = try StegoContainer.seal(payload, key: key)
        let shards = try StegoShard.split(container, count: 3)
        #expect(shards.count == 3)
        #expect(try StegoShard.join(Array(shards.reversed())) == container)
        #expect(try StegoContainer.open(StegoShard.join([shards[1], shards[2], shards[0]]), key: key) == payload)
        #expect(throws: StegoError.self) { try StegoShard.join(Array(shards.dropLast())) }
        #expect(throws: StegoError.self) { try StegoShard.join([shards[0], shards[0], shards[2]]) }
        let another = try StegoShard.split(container, count: 3)
        #expect(throws: StegoError.self) { try StegoShard.join([shards[0], another[1], shards[2]]) }
        var damaged = shards
        damaged[0][damaged[0].count - 1] ^= 1
        #expect(throws: StegoError.self) { try StegoShard.join(damaged) }
    }

    @Test func hostileVersionsLengthsAndCountsFailClosed() throws {
        let container = try StegoContainer.seal(Data(), key: StegoContainer.generateKey())
        for count in [0, 1, 33, Int.max] {
            #expect(throws: StegoError.self) { try StegoShard.split(container, count: count) }
        }
        let shards = try StegoShard.split(container, count: 2)
        for offset in [8, 25, 29, 33, 37] {
            var damaged = shards
            damaged[0][offset] = 255
            #expect(throws: StegoError.self) { try StegoShard.join(damaged) }
        }
        #expect(throws: StegoError.self) { try StegoShard.join([]) }
        #expect(throws: StegoError.self) { try StegoShard.join([Data([1]), Data([2])]) }
    }

    @Test func multiPNGLoaderRoundTripsWithoutDependingOnInputOrder() throws {
        let dir = try TestDirectory()
        defer { dir.remove() }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=")!
        let key = StegoContainer.generateKey(), payload = Data("resource".utf8)
        let outputs = try StegoShard.embed(payload, key: key, carriers: [png, png, png])
        var urls: [URL] = []
        for (index, data) in outputs.enumerated() {
            let url = dir.url.appendingPathComponent("part-\(index).png")
            try data.write(to: url); urls.append(url)
        }
        #expect(try StegoResourceLoader.loadShards(from: urls.reversed(), key: key) == payload)
        #expect(throws: StegoError.self) { try StegoResourceLoader.loadShards(from: Array(urls.dropLast()), key: key) }
    }
}
