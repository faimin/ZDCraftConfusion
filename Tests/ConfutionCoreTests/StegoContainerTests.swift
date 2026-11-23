import Foundation
import Testing
import CryptoKit
@testable import ConfutionCore

struct StegoContainerTests {
    @Test func authenticatedMalformedFramesCannotExpandBeyondBudget() throws {
        let key = StegoContainer.generateKey()
        let header = Data("CFSTEG01".utf8) + Data([1, 1])
        for frame in [Data([0]), Data([0,0,0,0,5,1]), Data([2,0,0,0,0]), Data([1,255,255,255,255,0]), Data([1,0,0,0,4,0,0,0])] {
            let box = try AES.GCM.seal(frame, using: SymmetricKey(data: key), authenticating: header)
            let container = header + (try #require(box.combined))
            #expect(throws: (any Error).self) { try StegoContainer.open(container, key: key) }
        }
    }
    @Test func compressesRepetitiveInputButPreservesIncompressibleAndEmptyBytes() throws {
        let key = StegoContainer.generateKey()
        let input = Data(repeating: 65, count: 100_000)
        let sealed = try StegoContainer.seal(input, key: key)
        #expect(sealed.count < 1_000)
        #expect(try StegoContainer.open(sealed, key: key) == input)
        for size in [0, 1, 255, 4096] {
            let payload = Data((0..<size).map { UInt8(truncatingIfNeeded: $0) })
            #expect(try StegoContainer.open(StegoContainer.seal(payload, key: key), key: key) == payload)
        }
    }
    @Test func authenticatedRoundTripUsesFreshNonceAndRejectsWrongKeyAndTampering() throws {
        let key = StegoContainer.generateKey()
        #expect(key.count == 32)
        for payload in [Data(), Data("private payload 🐈".utf8), Data(repeating: 42, count: 100_000)] {
            let sealed = try StegoContainer.seal(payload, key: key)
            #expect(try StegoContainer.open(sealed, key: key) == payload)
            #expect(try StegoContainer.seal(payload, key: key) != sealed)
            #expect(throws: (any Error).self) { try StegoContainer.open(sealed, key: StegoContainer.generateKey()) }
            var corrupted = sealed
            corrupted[corrupted.count - 1] ^= 1
            #expect(throws: (any Error).self) { try StegoContainer.open(corrupted, key: key) }
        }
    }

    @Test func limitsKeysAndVersionsFailClosed() throws {
        let key = StegoContainer.generateKey()
        #expect(throws: StegoError.self) { try StegoContainer.seal(Data(), key: Data(repeating: 0, count: 16)) }
        #expect(throws: StegoError.self) { try StegoContainer.seal(Data(repeating: 0, count: StegoContainer.maxPayloadBytes + 1), key: key) }
        let sealed = try StegoContainer.seal(Data("test".utf8), key: key)
        for length in [0, 4, 10, sealed.count - 1] {
            #expect(throws: (any Error).self) { try StegoContainer.open(Data(sealed.prefix(length)), key: key) }
        }
        var future = sealed
        future[8] = 2
        #expect(throws: StegoError.self) { try StegoContainer.open(future, key: key) }
    }
}
