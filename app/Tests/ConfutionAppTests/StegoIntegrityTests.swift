import Foundation
import Testing
@testable import ConfutionApp

@Test func stegoExtractionRejectsCorruptChecksumAndTruncation() throws {
    var payload = try StegoCore.carrierPayload(totalChunks: 1, chunks: [(0, Data("HELLO".utf8))])
    payload[payload.count - 5] ^= 1
    #expect(throws: (any Error).self) { try StegoCore.extractChunks(from: payload) }
    #expect(throws: (any Error).self) { try StegoCore.extractChunks(from: Data(payload.dropLast(4))) }
}

@Test func stegoRoundTripsMarkerInsideBinaryPayload() throws {
    let raw = Data([1, 2]) + Data(ConfutionConstants.stegoMarker) + Data([0, 0, 0, 0, 0, 0, 5])
    let payload = try StegoCore.carrierPayload(totalChunks: 1, chunks: [(0, raw)])
    let extracted = try StegoCore.extractChunks(from: Data(ConfutionConstants.stegoMarker) + payload)
    #expect(extracted.total == 1)
    #expect(extracted.chunks.count == 1)
    #expect(extracted.chunks.first?.data == raw)
}

@Test func stegoEncodingRejectsUnrepresentableChunkCount() {
    let chunks = (0...65_535).map { (id: $0, data: Data()) }
    #expect(throws: (any Error).self) { try StegoCore.carrierPayload(totalChunks: chunks.count, chunks: chunks) }
}

@Test func stegoReassemblyRejectsDuplicateAndGappedIDs() {
    #expect(throws: (any Error).self) {
        try StegoCore.reassemble(chunks: [(0, Data([1])), (0, Data([2]))], key: "", decompress: false, decrypt: false)
    }
    #expect(throws: (any Error).self) {
        try StegoCore.reassemble(chunks: [(1, Data([1]))], key: "", decompress: false, decrypt: false)
    }
}

@Test func jsonCarriersNeverAppearInSafeSelection() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("stego-safe-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try Data("{\"v\":1}".utf8).write(to: directory.appendingPathComponent("animation.json"))
    let carriers = FileScanner.scanCarriers(root: directory.path)
    #expect(carriers.count == 1)
    #expect(carriers.first?.safetyLevel == "low")
}

@Test func stegoReassemblyRequiresEveryDeclaredChunkAndConsistentTotals() throws {
    let first = try StegoCore.extractChunks(from: StegoCore.carrierPayload(totalChunks: 2, chunks: [(0, Data("HELLO".utf8))]))
    #expect(throws: (any Error).self) {
        try StegoCore.reassemble(carriers: [first], key: "", decompress: false, decrypt: false)
    }
    let second = try StegoCore.extractChunks(from: StegoCore.carrierPayload(totalChunks: 3, chunks: [(1, Data("WORLD".utf8))]))
    #expect(throws: (any Error).self) {
        try StegoCore.reassemble(carriers: [first, second], key: "", decompress: false, decrypt: false)
    }
    #expect(throws: (any Error).self) {
        try StegoCore.reassemble(carriers: [first, first], key: "", decompress: false, decrypt: false)
    }
}

@Test func stegoManifestDigestDetectsMixedPayloadsAndWrongKey() throws {
    let hash = "0b21b7db59cd154904fac6336fa7d2be1bab38d632794f281549584068cdcb74"
    let first = try StegoCore.extractChunks(from: StegoCore.carrierPayload(totalChunks: 2, chunks: [(0, Data("HELLO".utf8))]))
    let second = try StegoCore.extractChunks(from: StegoCore.carrierPayload(totalChunks: 2, chunks: [(1, Data("WORLD".utf8))]))
    let actual = try StegoCore.reassemble(carriers: [second, first], key: "", decompress: false, decrypt: false,
                                         expectedSHA256: hash, expectedOriginalSize: 10)
    #expect(actual == Data("HELLOWORLD".utf8))
    let mixed = try StegoCore.extractChunks(from: StegoCore.carrierPayload(totalChunks: 2, chunks: [(1, Data("OTHER".utf8))]))
    #expect(throws: (any Error).self) {
        try StegoCore.reassemble(carriers: [first, mixed], key: "", decompress: false, decrypt: false, expectedSHA256: hash)
    }
    #expect(throws: (any Error).self) {
        try StegoCore.reassemble(carriers: [first, second], key: "wrong-key", decompress: false, decrypt: true, expectedSHA256: hash)
    }
    #expect(throws: (any Error).self) {
        try StegoCore.reassemble(carriers: [first, second], key: "", decompress: false, decrypt: false, expectedOriginalSize: 11)
    }
}

@Test func stegoEncodingRejectsInvalidIDsAndTotalsBeforeConversion() {
    for (total, id) in [(0, 0), (-1, 0), (1, -1), (1, 1)] {
        #expect(throws: (any Error).self) {
            try StegoCore.carrierPayload(totalChunks: total, chunks: [(id, Data([1]))])
        }
    }
}
