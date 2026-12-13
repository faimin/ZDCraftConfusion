import Foundation
import Testing
@testable import ConfutionApp

private func stegoRecoveryFixture(_ suffix: String) throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("stego-recovery-\(suffix)-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

@Test func stegoRecoveryAcceptsUnusedUnmarkedCarriersFromOriginalSelection() throws {
    let root = try stegoRecoveryFixture("selection")
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("secret.txt")
    let carriers = [root.appendingPathComponent("one.bin"), root.appendingPathComponent("two.bin")]
    try Data("secret".utf8).write(to: source)
    for carrier in carriers { try Data("carrier".utf8).write(to: carrier) }
    let embedded = try StegoFileOperations.embed(source: source.path, carriers: carriers.map(\.path), key: "", compress: false, encrypt: false, chunkSize: 4096)
    #expect(embedded.manifest.carriers.count == 1)
    let result = try StegoFileOperations.extract(carriers: carriers.map(\.path), source: source.path, key: "")
    #expect(try Data(contentsOf: URL(fileURLWithPath: result.path)) == Data("secret".utf8))
}

@Test func stegoRecoveryUsesCarrierDigestsAfterMovingAndRenamingFiles() throws {
    let root = try stegoRecoveryFixture("moved")
    defer { try? FileManager.default.removeItem(at: root) }
    let before = root.appendingPathComponent("before"), after = root.appendingPathComponent("after")
    try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
    let source = before.appendingPathComponent("secret.txt"), carrier = before.appendingPathComponent("one.bin")
    try Data("secret".utf8).write(to: source)
    try Data("carrier".utf8).write(to: carrier)
    _ = try StegoFileOperations.embed(source: source.path, carriers: [carrier.path], key: "", compress: false, encrypt: false, chunkSize: 4096)
    try FileManager.default.moveItem(at: before, to: after)
    let renamed = after.appendingPathComponent("renamed.dat")
    try FileManager.default.moveItem(at: after.appendingPathComponent("one.bin"), to: renamed)
    let result = try StegoFileOperations.extract(carriers: [renamed.path], source: "", key: "")
    #expect(try Data(contentsOf: URL(fileURLWithPath: result.path)) == Data("secret".utf8))
}

@Test func stegoRecoveryRejectsMissingDamagedDuplicatedAndMixedCarriers() throws {
    let root = try stegoRecoveryFixture("invalid")
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("secret.txt")
    let first = root.appendingPathComponent("one.bin"), second = root.appendingPathComponent("two.bin")
    try Data("HELLOWORLD".utf8).write(to: source)
    for carrier in [first, second] { try Data("carrier".utf8).write(to: carrier) }
    _ = try StegoFileOperations.embed(source: source.path, carriers: [first.path, second.path], key: "", compress: false, encrypt: false, chunkSize: 5)
    #expect(throws: (any Error).self) { try StegoFileOperations.extract(carriers: [first.path], source: source.path, key: "") }
    let originalSecond = try Data(contentsOf: second)
    var damaged = originalSecond
    damaged[0] ^= 1 // Prefix corruption preserves payload CRC; full-carrier digest must catch it.
    try damaged.write(to: second)
    #expect(throws: (any Error).self) { try StegoFileOperations.extract(carriers: [first.path, second.path], source: source.path, key: "") }
    try originalSecond.write(to: second)
    let duplicate = root.appendingPathComponent("duplicate.bin")
    try FileManager.default.copyItem(at: first, to: duplicate)
    #expect(throws: (any Error).self) { try StegoFileOperations.extract(carriers: [first.path, second.path, duplicate.path], source: source.path, key: "") }
    let mixed = root.appendingPathComponent("mixed.bin")
    try StegoCore.carrierPayload(totalChunks: 1, chunks: [(0, Data("unrelated".utf8))]).write(to: mixed)
    #expect(throws: (any Error).self) { try StegoFileOperations.extract(carriers: [first.path, second.path, mixed.path], source: source.path, key: "") }
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("restored-secret.txt").path))
}

@Test func stegoRecoveryReadsLegacyManifestAfterRelocationAndChecksOriginalHash() throws {
    let root = try stegoRecoveryFixture("legacy")
    defer { try? FileManager.default.removeItem(at: root) }
    let before = root.appendingPathComponent("before"), after = root.appendingPathComponent("after")
    try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
    let carrier = before.appendingPathComponent("one.bin"), unused = before.appendingPathComponent("unused.bin")
    let payload = Data("legacy secret".utf8)
    try StegoCore.carrierPayload(totalChunks: 1, chunks: [(0, payload)]).write(to: carrier)
    try Data("unused".utf8).write(to: unused)
    let manifest = before.appendingPathComponent("steg-manifest.json")
    let legacy: [String: Any] = ["magic": "STEG_V2", "compressed": false, "encrypted": false,
        "sha256": "4fa8fb128dc55f8fe21373463e2a0e1e3072aa7921b6db0d01d7c862270ad8c9",
        "originalSize": 13, "chunkSize": 4096, "carriers": [carrier.path, unused.path]]
    try JSONSerialization.data(withJSONObject: legacy).write(to: manifest)
    try FileManager.default.moveItem(at: before, to: after)
    let result = try StegoFileOperations.extract(carriers: [after.appendingPathComponent("one.bin").path, after.appendingPathComponent("unused.bin").path], source: "", key: "")
    #expect(try Data(contentsOf: URL(fileURLWithPath: result.path)) == payload)
    try FileManager.default.removeItem(atPath: result.path)
    var invalid = legacy
    invalid["sha256"] = String(repeating: "0", count: 64)
    try JSONSerialization.data(withJSONObject: invalid).write(to: after.appendingPathComponent("steg-manifest.json"))
    #expect(throws: (any Error).self) { try StegoFileOperations.extract(carriers: [after.appendingPathComponent("one.bin").path], source: "", key: "") }
    invalid.removeValue(forKey: "sha256")
    try JSONSerialization.data(withJSONObject: invalid).write(to: after.appendingPathComponent("steg-manifest.json"))
    #expect(throws: (any Error).self) { try StegoFileOperations.extract(carriers: [after.appendingPathComponent("one.bin").path], source: "", key: "") }
}

@Test func stegoRecoveryBoundsManifestBytesBeforeDecoding() throws {
    let root = try stegoRecoveryFixture("manifest-limit")
    defer { try? FileManager.default.removeItem(at: root) }
    let carrier = root.appendingPathComponent("one.bin")
    try StegoCore.carrierPayload(totalChunks: 1, chunks: [(0, Data("secret".utf8))]).write(to: carrier)
    try Data(repeating: 32, count: 4 * 1024 * 1024 + 1).write(to: root.appendingPathComponent("steg-manifest.json"))
    do {
        _ = try StegoFileOperations.extract(carriers: [carrier.path], source: "", key: "")
        Issue.record("Oversized manifest must be rejected")
    } catch { #expect(error.localizedDescription.contains("4 MiB")) }
}

@Test func stegoEmbeddingRejectsSourceSymlinkThatResolvesToCarrier() throws {
    let root = try stegoRecoveryFixture("source-alias")
    defer { try? FileManager.default.removeItem(at: root) }
    let carrier = root.appendingPathComponent("carrier.bin"), source = root.appendingPathComponent("source-link.txt")
    try Data("original".utf8).write(to: carrier)
    try FileManager.default.createSymbolicLink(at: source, withDestinationURL: carrier)
    #expect(throws: (any Error).self) {
        try StegoFileOperations.embed(source: source.path, carriers: [carrier.path], key: "", compress: false, encrypt: false, chunkSize: 4096)
    }
    #expect(try Data(contentsOf: carrier) == Data("original".utf8))
}

@Test func stegoRecoveryBoundsCombinedManifestBytes() throws {
    let root = try stegoRecoveryFixture("combined-limit")
    defer { try? FileManager.default.removeItem(at: root) }
    let payload = Data("legacy secret".utf8)
    var paths: [String] = []
    for index in 0..<6 {
        let directory = root.appendingPathComponent("directory-\(index)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let carrier = directory.appendingPathComponent("carrier-\(index).bin")
        // Every file is a complete, individually valid marked carrier. Size
        // limits must take effect before the later mixed-payload rejection.
        try StegoCore.carrierPayload(totalChunks: 1, chunks: [(0, payload)]).write(to: carrier)
        paths.append(carrier.path)
    }
    let legacy: [String: Any] = ["magic": "STEG_V2", "compressed": false, "encrypted": false,
        "sha256": "4fa8fb128dc55f8fe21373463e2a0e1e3072aa7921b6db0d01d7c862270ad8c9",
        "originalSize": 13, "chunkSize": 4096, "carriers": paths]
    let encoded = try JSONSerialization.data(withJSONObject: legacy)
    for path in paths {
        let padded = encoded + Data(repeating: 32, count: 3 * 1024 * 1024 - encoded.count)
        try padded.write(to: URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("steg-manifest.json"))
    }
    do {
        _ = try StegoFileOperations.extract(carriers: paths, source: "", key: "")
        Issue.record("Combined manifest budget must be enforced")
    } catch { #expect(error.localizedDescription.contains("16 MiB")) }
}
