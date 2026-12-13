import Foundation
import SwiftUI
import Testing
@testable import ConfutionApp

@MainActor @Test func originalBuildDefaultsAllowMissingProjectWithoutClaimingVerification() async throws {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    #expect(state.buildSettings.performsBuildValidation)
    #expect(!state.buildSettings.requireBuild)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("build-toggle-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let source = root.appendingPathComponent("File.swift")
    try "let original = 1".write(to: source, atomically: true, encoding: .utf8)
    let result = await ProjectCompilation(journalRoot: root.appendingPathComponent("journals")).validateCandidates(candidates: [source.path: "let candidate = 2"],
        root: root.path, settings: state.buildSettings)
    #expect(result.accepted && !result.buildVerified)
    #expect(result.detail.contains("未验证"))
    #expect(try String(contentsOf: source, encoding: .utf8) == "let original = 1")
    if ProcessInfo.processInfo.environment["CONFUTION_BUILD_SETTINGS_SHOTS"] == "1" {
        let appRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let shots = appRoot.appendingPathComponent("shots")
        try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        let binding = Binding(get: { state.buildSettings }, set: { state.buildSettings = $0 })
        try await renderReviewArtifact(BuildValidationSettingsView(settings: binding).padding(20),
            size: .init(width: 650, height: 420), to: shots.appendingPathComponent("build-validation-default.png"))
        state.buildSettings.performsBuildValidation = false
        try await renderReviewArtifact(BuildValidationSettingsView(settings: binding).padding(20),
            size: .init(width: 650, height: 420), to: shots.appendingPathComponent("build-validation-disabled.png"))
    }
}

@Test func legacyBuildSettingsMigrateForcedStrictDefaultToOriginalRule() throws {
    let legacy = Data(#"{"projectPath":"/fixture/App.xcodeproj","scheme":"Fixture","destination":"generic/platform=macOS","customCommand":"","workingDirectory":"/fixture","requireBuild":true}"#.utf8)
    let settings = try JSONDecoder().decode(BuildValidationSettings.self, from: legacy)
    #expect(settings.performsBuildValidation)
    #expect(!settings.requireBuild)
    #expect(settings.projectPath == "/fixture/App.xcodeproj")
    #expect(settings.scheme == "Fixture")
}

private struct BuildToggleFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("build-toggle-\(UUID())")
    var compiler: ProjectCompilation { ProjectCompilation(journalRoot: root.appendingPathComponent("journals")) }
    var source: URL { root.appendingPathComponent("File.swift") }
    var marker: URL { root.appendingPathComponent("build-ran") }
    var file: SourceFileRef { .init(relativePath: "File.swift", absolutePath: source.path, size: 0) }
    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "let original = 1".write(to: source, atomically: true, encoding: .utf8)
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
    var settings: BuildValidationSettings {
        var value = BuildValidationSettings()
        value.requireBuild = true
        value.projectPath = root.appendingPathComponent("Missing.xcodeproj").path
        value.workingDirectory = root.path
        value.customCommand = "printf 'ran' > build-ran; exit 7"
        return value
    }
}

@Test func disabledFullBuildSkipsDiscoveryAndCommandForGeneratedAndBatchCandidates() async throws {
    let fixture = try BuildToggleFixture(); defer { fixture.remove() }
    var settings = fixture.settings
    settings.performsBuildValidation = false
    let generated = await RefactorValidation.validate(code: "let candidate = 2", file: fixture.file,
        root: fixture.root.path, buildSettings: settings, compiler: fixture.compiler)
    let batch = await fixture.compiler.validateCandidates(candidates: [fixture.source.path: "let candidate = 2"],
        root: fixture.root.path, settings: settings)
    settings.customCommand = "" // Invalid explicit project would fail if discovery ran.
    let noDiscovery = await fixture.compiler.validateCandidates(candidates: [fixture.source.path: "let candidate = 2"],
        root: fixture.root.path, settings: settings)
    #expect(generated.accepted && !generated.buildVerified)
    #expect(batch.accepted && !batch.buildVerified)
    #expect(noDiscovery.accepted && !noDiscovery.buildVerified)
    #expect(batch.detail.contains("已关闭"))
    #expect(!FileManager.default.fileExists(atPath: fixture.marker.path))
    #expect(try String(contentsOf: fixture.source, encoding: .utf8) == "let original = 1")
}

@Test func disabledFullBuildDoesNotAddStandaloneSwiftSyntaxGate() async throws {
    let fixture = try BuildToggleFixture(); defer { fixture.remove() }
    var settings = fixture.settings
    settings.performsBuildValidation = false
    let result = await RefactorValidation.validate(code: "struct Broken {", file: fixture.file,
        root: fixture.root.path, buildSettings: settings, compiler: fixture.compiler)
    #expect(result.accepted && !result.buildVerified)
    #expect(result.detail.contains("已关闭"))
    #expect(!FileManager.default.fileExists(atPath: fixture.marker.path))
}

@Test func missingProjectDoesNotAddStandaloneSwiftSyntaxGate() async throws {
    let fixture = try BuildToggleFixture(); defer { fixture.remove() }
    let result = await RefactorValidation.validate(code: "struct Incomplete {", file: fixture.file,
        root: fixture.root.path, compiler: fixture.compiler)
    #expect(result.accepted && !result.buildVerified)
    #expect(result.detail.contains("未找到"))
    #expect(try String(contentsOf: fixture.source, encoding: .utf8) == "let original = 1")
}

@Test func actualBuildResultDecidesAcceptanceInsteadOfStandaloneParser() async throws {
    let fixture = try BuildToggleFixture(); defer { fixture.remove() }
    var settings = fixture.settings
    settings.customCommand = "printf ran > build-ran; exit 0"
    let accepted = await RefactorValidation.validate(code: "struct ProjectSpecificSyntax {", file: fixture.file,
        root: fixture.root.path, buildSettings: settings, compiler: fixture.compiler)
    #expect(accepted.accepted && accepted.buildVerified)
    #expect(FileManager.default.fileExists(atPath: fixture.marker.path))
    settings.customCommand = "exit 65"
    let rejected = await RefactorValidation.validate(code: "let completeResult = 42", file: fixture.file,
        root: fixture.root.path, buildSettings: settings, compiler: fixture.compiler)
    #expect(!rejected.accepted && !rejected.buildVerified)
    #expect(try String(contentsOf: fixture.source, encoding: .utf8) == "let original = 1")
}

@Test func enabledFullBuildActuallyRunsAndRejectsFailedBuildEvenWhenMissingProjectIsAllowed() async throws {
    let fixture = try BuildToggleFixture(); defer { fixture.remove() }
    var settings = fixture.settings
    settings.performsBuildValidation = true
    settings.requireBuild = false
    let result = await fixture.compiler.validateCandidates(candidates: [fixture.source.path: "let candidate = 2"],
        root: fixture.root.path, settings: settings)
    #expect(!result.accepted && !result.buildVerified)
    #expect(FileManager.default.fileExists(atPath: fixture.marker.path))
    #expect(try String(contentsOf: fixture.source, encoding: .utf8) == "let original = 1")
}

@MainActor @Test func fullBuildSwitchPersistsExplicitNewChoices() throws {
    let storage = MemoryConfigurationStorage()
    let state = AppState(detectAgents: false, configurationStore: storage)
    state.buildSettings.performsBuildValidation = false
    state.buildSettings.requireBuild = true
    state.buildSettings.scheme = "KeptScheme"
    state.saveConfiguration()
    let restored = AppState(detectAgents: false, configurationStore: storage)
    #expect(!restored.buildSettings.performsBuildValidation)
    #expect(restored.buildSettings.requireBuild)
    #expect(restored.buildSettings.scheme == "KeptScheme")
}

@MainActor @Test func applyingReviewedCandidateRespectsDisabledFullBuildAndKeepsBackup() async throws {
    let fixture = try BuildToggleFixture(); defer { fixture.remove() }
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings = fixture.settings
    state.buildSettings.performsBuildValidation = false
    state.candidateSourceRoot = fixture.root.path
    state.candidates = [fixture.source.path: "let candidate = 2"]
    state.validateCandidateBuild()
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(state.candidateBuildStatus.contains("已关闭"))
    #expect(try String(contentsOf: fixture.source, encoding: .utf8) == "let original = 1")
    state.applyReviewedCandidates(paths: [fixture.source.path], expectedCandidates: state.candidates,
        originals: [fixture.source.path: Data("let original = 1".utf8)])
    while state.isRunning { try await Task.sleep(for: .milliseconds(10)) }
    #expect(try String(contentsOf: fixture.source, encoding: .utf8) == "let candidate = 2")
    #expect(try String(contentsOfFile: fixture.source.path + ConfutionConstants.backupSuffix, encoding: .utf8) == "let original = 1")
    #expect(state.candidates.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: fixture.marker.path))
}
