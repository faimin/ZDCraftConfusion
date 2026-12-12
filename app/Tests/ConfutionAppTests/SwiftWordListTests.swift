import Foundation
import Testing
@testable import ConfutionApp

@Test func diskWordListsPreserveCustomWordsOrderDuplicatesAndEmptyFiles() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("wordlists-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let nouns = root.appendingPathComponent("nouns.txt")
    let words = "  alpha  \r\n\nalpha\n Beta \n"
    try words.write(to: nouns, atomically: true, encoding: .utf8)
    try "\n  \n".write(to: root.appendingPathComponent("animals.txt"), atomically: true, encoding: .utf8)
    let loaded = try SwiftWordListStore.prepareAndLoad(directory: root)
    #expect(loaded.nouns == ["alpha", "alpha", "Beta"])
    #expect(loaded.animals.isEmpty)
    #expect(loaded.iosSuffixes == SwiftNamingRules.WordLists.builtIn.iosSuffixes)
    #expect(try String(contentsOf: nouns, encoding: .utf8) == words)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).count == 8)
    #expect(try SwiftWordListStore.prepareAndLoad(directory: root).nouns == loaded.nouns)
}

@Test func unreadableWordListDoesNotSilentlyUseBuiltInVocabulary() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("wordlist-invalid-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let nouns = root.appendingPathComponent("nouns.txt")
    let invalid = Data([0xff, 0xfe, 0xff])
    try invalid.write(to: nouns)
    #expect(throws: (any Error).self) { try SwiftWordListStore.prepareAndLoad(directory: root) }
    #expect(try Data(contentsOf: nouns) == invalid)
}

@MainActor @Test func mappingGenerationReloadsSavedCustomWordLists() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("wordlist-mapping-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try SwiftWordListStore.prepareAndLoad(directory: root)
    try "Fixture\n".write(to: root.appendingPathComponent("business_domains.txt"), atomically: true, encoding: .utf8)
    try "Harness\n".write(to: root.appendingPathComponent("ios_suffixes.txt"), atomically: true, encoding: .utf8)
    let store = MemoryConfigurationStorage()
    let state = AppState(detectAgents: false, configurationStore: store)
    state.swiftWordListsDirectory = root.path
    state.swiftStrategy = "ios_standard"
    state.swiftPrefix = "ZD"
    state.saveConfiguration()
    let restored = AppState(detectAgents: false, configurationStore: store)
    #expect(restored.swiftWordListsDirectory == root.path)
    restored.swiftClasses = [.init(name: "AccountService", file: "Feature.swift")]
    restored.generateSwiftMapping()
    #expect(restored.swiftMapping.first?.newName == "ZDFixtureHarness")
    try "Updated\n".write(to: root.appendingPathComponent("business_domains.txt"), atomically: true, encoding: .utf8)
    restored.generateSwiftMapping()
    #expect(restored.swiftMapping.first?.newName == "ZDUpdatedHarness")
}
