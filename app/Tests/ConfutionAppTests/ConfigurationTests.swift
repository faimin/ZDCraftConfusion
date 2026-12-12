import Foundation
import Testing
@testable import ConfutionApp

@MainActor
@Test func savedConfigurationRestoresModelsAndOptions() throws {
    let store = MemoryConfigurationStorage()
    let state = AppState(detectAgents: false, configurationStore: store)
    state.projectPath = "/fixture/source"
    state.apiConfigs = [APIConfig(name: "fixture", provider: "本地 GGUF 模型", apiKey: "fixture-secret", model: "/fixture/model.gguf")]
    state.selectedConfigID = state.apiConfigs.first?.id
    state.codeSwitchUseMainDir = false
    state.codeSwitchCustomDirectory = "/fixture/export"
    state.candidateOutputUseMainDirectory = false
    state.candidateOutputDirectory = "/fixture/candidates"
    state.buildSettings.projectPath = "/fixture/App.xcodeproj"
    state.buildSettings.scheme = "FixtureScheme"
    state.buildSettings.requireBuild = true // An explicit strict choice must persist.
    state.injRatio = 47
    state.blacklistRules = ["/fixture/"]
    state.saveConfiguration()
    let restored = AppState(detectAgents: false, configurationStore: store)
    #expect(restored.projectPath == state.projectPath)
    #expect(restored.apiConfigs == state.apiConfigs)
    #expect(restored.selectedConfigID == state.selectedConfigID)
    #expect(restored.codeSwitchCustomDirectory == "/fixture/export")
    #expect(!restored.codeSwitchUseMainDir)
    #expect(restored.candidateOutputDirectory == "/fixture/candidates")
    #expect(!restored.candidateOutputUseMainDirectory)
    #expect(restored.buildSettings.projectPath == "/fixture/App.xcodeproj")
    #expect(restored.buildSettings.scheme == "FixtureScheme")
    #expect(restored.buildSettings.requireBuild)
    #expect(restored.injRatio == 47)
    #expect(restored.blacklistRules == ["/fixture/"])
    #expect(!restored.logs.contains { $0.text.contains("fixture-secret") })
}

@MainActor
@Test func customOutputPreservesSourceAndRetainsFailedCandidates() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("export-tests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = directory.appendingPathComponent("source")
    let output = directory.appendingPathComponent("output")
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    let file = source.appendingPathComponent("Feature.swift")
    try "original".write(to: file, atomically: true, encoding: .utf8)
    let state = AppState(detectAgents: false)
    state.buildSettings.requireBuild = false // Output transaction fixture has no build system.
    state.projectPath = source.path
    state.candidateOutputUseMainDirectory = false
    state.candidateOutputDirectory = output.path
    state.candidates = [file.path: "rewritten"]
    state.applyCandidates()
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(try String(contentsOf: file, encoding: .utf8) == "original")
    #expect(try String(contentsOf: output.appendingPathComponent("Feature.swift"), encoding: .utf8) == "rewritten")
    #expect(state.candidates.isEmpty)
    let outside = directory.appendingPathComponent("outside.swift")
    state.candidates = [outside.path: "must not write"]
    state.applyCandidates()
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(state.candidates.count == 1)
    #expect(!FileManager.default.fileExists(atPath: outside.path))
    try "outside original".write(to: outside, atomically: true, encoding: .utf8)
    let link = source.appendingPathComponent("Linked.swift")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
    state.candidateOutputUseMainDirectory = true
    state.candidates = [link.path: "must not overwrite"]
    state.applyCandidates()
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(try String(contentsOf: outside, encoding: .utf8) == "outside original")
    #expect(state.candidates.count == 1)
}
