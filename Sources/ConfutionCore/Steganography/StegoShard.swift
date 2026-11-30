import Foundation
import CryptoKit

/// Unkeyed shard framing detects assembly mistakes; only opening the reassembled
/// AES-GCM container authenticates it. No partial plaintext is ever returned.
public enum StegoShard {
    public static let maxShards = 32
    public static let maxAggregateCarrierBytes = 64 * 1024 * 1024
    private static let magic = Data("CFSHARD1".utf8) + Data([1])
    private static let headerBytes = 73

    public static func split(_ container: Data, count: Int) throws -> [Data] {
        let container = Data(container)
        guard (2...maxShards).contains(count), container.count >= count,
              container.count <= PNGCarrier.maxContainerBytes else { throw StegoError.sizeLimit }
        let identity = Data(SHA256.hash(data: StegoContainer.generateKey()).prefix(16))
        let digest = Data(SHA256.hash(data: container))
        let width = (container.count + count - 1) / count
        // Balanced segments always nonempty, even when count approaches size.
        return (0..<count).map { index in
            let start = container.count * index / count
            let end = container.count * (index + 1) / count
            assert(end - start <= width)
            return magic + identity + be(index) + be(count) + be(container.count) + be(end - start) + digest + container[start..<end]
        }
    }

    public static func join(_ shards: [Data]) throws -> Data {
        guard (2...maxShards).contains(shards.count) else { throw StegoError.sizeLimit }
        var parts: [Int: Data] = [:]
        var group: Data?
        var expectedDigest: Data?
        var expectedSize: Int?
        var accumulated = 0
        for input in shards {
            let shard = Data(input)
            guard shard.count >= headerBytes, shard.count <= PNGCarrier.maxContainerBytes,
                  shard.prefix(9) == magic else { throw StegoError.invalidContainer }
            let identity = shard.subdata(in: 9..<25)
            let index = read(shard, 25), count = read(shard, 29)
            let total = read(shard, 33), length = read(shard, 37)
            let digest = shard.subdata(in: 41..<73)
            guard count == shards.count, index < count, length > 0,
                  total <= PNGCarrier.maxContainerBytes, total >= count,
                  length == shard.count - headerBytes, parts[index] == nil,
                  group == nil || group == identity,
                  expectedSize == nil || expectedSize == total,
                  expectedDigest == nil || expectedDigest == digest else { throw StegoError.invalidContainer }
            accumulated += length
            guard accumulated <= total else { throw StegoError.sizeLimit }
            group = identity; expectedSize = total; expectedDigest = digest
            parts[index] = Data(shard.dropFirst(headerBytes))
        }
        guard accumulated == expectedSize else { throw StegoError.invalidContainer }
        var result = Data()
        result.reserveCapacity(accumulated)
        for index in 0..<shards.count {
            guard let part = parts[index] else { throw StegoError.invalidContainer }
            result += part
        }
        guard Data(SHA256.hash(data: result)) == expectedDigest else { throw StegoError.invalidContainer }
        return result
    }

    public static func embed(_ payload: Data, key: Data, carriers: [Data]) throws -> [Data] {
        guard (2...maxShards).contains(carriers.count) else { throw StegoError.sizeLimit }
        var bytes = 0
        for carrier in carriers {
            guard carrier.count <= PNGCarrier.maxCarrierBytes else { throw StegoError.sizeLimit }
            bytes += carrier.count
            guard bytes <= maxAggregateCarrierBytes else { throw StegoError.sizeLimit }
        }
        let shards = try split(StegoContainer.seal(payload, key: key), count: carriers.count)
        let outputSize = bytes + shards.reduce(0) { $0 + $1.count + StegoCarrier.maxOverhead(forContainerBytes: $1.count) }
        guard outputSize <= maxAggregateCarrierBytes else { throw StegoError.sizeLimit }
        return try zip(shards, carriers).map { try StegoCarrier.embed($0, in: $1) }
    }

    private static func be(_ n: Int) -> Data {
        let value = UInt32(n)
        return Data([UInt8(value >> 24), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
    }
    private static func read(_ data: Data, _ offset: Int) -> Int {
        Int(data[offset..<offset + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
    }
}
