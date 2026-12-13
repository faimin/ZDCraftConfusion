import Foundation
import Testing
@testable import ConfutionApp

private let injectionSource = "- (int)work { return 1; }\n"

@MainActor private func injectionFixture() throws -> (AppState, URL, URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("review-file-safety-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("Feature.m")
    try injectionSource.write(to: file, atomically: true, encoding: .utf8)
    let state = AppState(detectAgents: false)
    state.injectionPath = root.path
    state.blacklistRules = []
    state.injRatio = 100
    state.injRandomized = false
    return (state, root, file)
}

@MainActor private func settleFileOperation(_ state: AppState) async throws {
    await Task.yield()
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while state.isRunning && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!state.isRunning)
}

@MainActor @Test func reviewInjectionRespectsDeselectedLanguage() async throws {
    let (state, root, file) = try injectionFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    state.injProcessObjC = false
    state.runInjection()
    try await settleFileOperation(state)
    #expect(try String(contentsOf: file, encoding: .utf8) == injectionSource)
    #expect(!FileManager.default.fileExists(atPath: file.path + ConfutionConstants.backupSuffix))
}

@MainActor @Test func reviewInjectionBackupFailureDoesNotModifySource() async throws {
    let (state, root, file) = try injectionFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(atPath: file.path + ConfutionConstants.backupSuffix, withIntermediateDirectories: true)
    state.runInjection()
    try await settleFileOperation(state)
    #expect(try String(contentsOf: file, encoding: .utf8) == injectionSource)
    #expect(!state.injectionLogText.contains("✅ 注入完成"))
}

@MainActor @Test func reviewInjectionImmediateStopDoesNotWriteQueuedFile() async throws {
    let (state, root, file) = try injectionFixture()
    defer { try? FileManager.default.removeItem(at: root) }
    state.runInjection()
    state.injectStopNote()
    try await settleFileOperation(state)
    #expect(try String(contentsOf: file, encoding: .utf8) == injectionSource)
    #expect(state.injectionLogText.contains("停止"))
}

@MainActor @Test func reviewStegoUnreadableCarrierRemainsIntact() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("review-carrier-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("payload.txt")
    let carrier = root.appendingPathComponent("carrier.bin")
    try Data("secret".utf8).write(to: source)
    let original = Data("DO NOT LOSE ORIGINAL".utf8)
    try original.write(to: carrier)
    try FileManager.default.setAttributes([.posixPermissions: 0o200], ofItemAtPath: carrier.path)
    let state = AppState(detectAgents: false)
    state.stegoSourcePath = source.path
    state.stegoCarriers = [CarrierRef(fileName: "carrier.bin", absolutePath: carrier.path, ext: ".bin", size: original.count, safety: "安全")]
    state.selectAllCarriers()
    state.embedStego()
    try await settleFileOperation(state)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: carrier.path)
    #expect(try Data(contentsOf: carrier) == original)
    #expect(!state.stegoResultText.contains("隐写完成"))
}

@Test func reviewStegoTransactionUsesManifestAndRestoresExactBytes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("review-stego-manifest-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("private data.txt")
    let first = root.appendingPathComponent("one.bin"), second = root.appendingPathComponent("two.dat")
    let original = Data("original carrier".utf8), secret = Data(repeating: 75, count: 1337)
    try secret.write(to: source)
    try original.write(to: first); try original.write(to: second)
    let result = try StegoFileOperations.embed(source: source.path, carriers: [first.path, second.path], key: "test-key",
        compress: false, encrypt: true, chunkSize: 512)
    #expect(result.manifest.totalChunks == 3)
    #expect(try Data(contentsOf: URL(fileURLWithPath: result.backupDirectory).appendingPathComponent("carrier-0.original")) == original)
    #expect(throws: (any Error).self) { try StegoFileOperations.extract(carriers: [first.path], source: source.path, key: "test-key") }
    #expect(throws: (any Error).self) { try StegoFileOperations.extract(carriers: [first.path, second.path], source: source.path, key: "wrong") }
    let extracted = try StegoFileOperations.extract(carriers: [first.path, second.path], source: source.path, key: "test-key")
    #expect(try Data(contentsOf: URL(fileURLWithPath: extracted.path)) == secret)
    // Never overwrite an already restored file, nor append another payload
    // and silently replace the only extraction manifest.
    #expect(throws: (any Error).self) { try StegoFileOperations.extract(carriers: [first.path, second.path], source: source.path, key: "test-key") }
    let before = try Data(contentsOf: first)
    #expect(throws: (any Error).self) { try StegoFileOperations.embed(source: source.path, carriers: [first.path], key: "", compress: false, encrypt: false, chunkSize: 512) }
    #expect(try Data(contentsOf: first) == before)
}

@Test func reviewStegoRejectsStructuredCarrierBeforeAnyWrite() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("review-stego-format-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("secret.txt"), binary = root.appendingPathComponent("a.bin"), json = root.appendingPathComponent("z.json")
    try Data("secret".utf8).write(to: source)
    try Data("binary".utf8).write(to: binary)
    try Data("{}".utf8).write(to: json)
    #expect(throws: (any Error).self) { try StegoFileOperations.embed(source: source.path, carriers: [binary.path, json.path], key: "", compress: false, encrypt: false, chunkSize: 512) }
    #expect(try Data(contentsOf: binary) == Data("binary".utf8))
    #expect(try JSONSerialization.jsonObject(with: Data(contentsOf: json)) is [String: Any])
}

@MainActor @Test func reviewRenameRollbackPreservesFirstBackupAndCanWriteNewVersion() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("review-rename-rollback-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("Feature.m")
    let original = "- (void)work { [self work]; }"
    try original.write(to: file, atomically: true, encoding: .utf8)
    let state = AppState(detectAgents: false)
    state.ocPath = root.path; state.blacklistRules = []
    state.ocMapping = [.init(oldName: "work", newName: "changedWork")]
    state.applyOCMapping(mappings: state.ocMapping)
    try await settleFileOperation(state)
    #expect(try String(contentsOf: file, encoding: .utf8).contains("changedWork"))
    state.rollbackOC()
    try await settleFileOperation(state)
    #expect(try String(contentsOf: file, encoding: .utf8) == original)
    #expect(try String(contentsOfFile: file.path + ConfutionConstants.backupSuffix, encoding: .utf8) == original)
}
