import Foundation
import Testing
@testable import ConfutionApp

@Test func dartResponseExtractionUsesDartFenceThenGenericFenceAndRejectsProse() {
    #expect(RefactorResponse.extractDart("说明\n```DART\nclass Feature {}\n```\n结束") == "class Feature {}")
    #expect(RefactorResponse.extractDart("```\nclass Feature {}\n```") == "class Feature {}")
    #expect(RefactorResponse.extractDart("import 'a.dart';\nclass Feature {}") != nil)
    #expect(RefactorResponse.extractDart("已完成重构") == nil)
}

@MainActor
@Test func stagedAgentSourceBypassesProseExtractionAndKeepOriginalHeuristic() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("agent-pipeline-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture isolates source processing from project builds.
    let dart = "// staged source\nmixin Feature { String label() => '保持'; }"
    #expect(RefactorResponse.code(from: dart, isDart: true, returnsSource: true, original: "mixin Feature {}") == dart)
    #expect(RefactorResponse.code(from: dart, isDart: true, returnsSource: false, original: "mixin Feature {}") == nil)
    let samples = [
        ("feature.swift", "let text = \"original\"", "let text = \"保持中文文案\"")
    ]
    for (name, original, candidate) in samples {
        let url = root.appendingPathComponent(name)
        try original.write(to: url, atomically: true, encoding: .utf8)
        let file = SourceFileRef(relativePath: name, absolutePath: url.path, size: 0)
        await state.runPerFileRefactor(config: APIConfig(name: "fixture"), files: [file], root: root.path, returnsSource: true) { _, _, _ in candidate }
        #expect(state.candidates[url.path] == candidate, "\(state.logs)")
        #expect(try String(contentsOf: url, encoding: .utf8) == original)
    }
}

@MainActor
@Test func realRefactorPipelineProtectsURLsAndRejectsRemovedAnchors() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("Feature.swift")
    let original = "// remove this comment\nlet endpoint = \"https://example.invalid/path\""
    try original.write(to: url, atomically: true, encoding: .utf8)
    let file = SourceFileRef(relativePath: "Feature.swift", absolutePath: url.path, size: 0)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.requireBuild = false // This fixture isolates URL protection from project builds.
    await state.runPerFileRefactor(config: APIConfig(name: "fixture"), files: [file], root: root.path) { _, code, prompt in
        #expect(!code.contains("remove this comment"))
        #expect(!prompt.contains("https://example.invalid/path"))
        #expect(prompt.contains("2~4"))
        return "```swift\n\(code)\n```"
    }
    #expect(state.candidates[url.path]?.contains("https://example.invalid/path") == true)
    #expect(try String(contentsOf: url, encoding: .utf8) == original)
    state.candidates.removeAll()
    await state.runPerFileRefactor(config: APIConfig(name: "fixture"), files: [file], root: root.path) { _, _, _ in "let endpoint = \"changed\"" }
    #expect(state.candidates.isEmpty)
    #expect(state.failedFiles.contains("Feature.swift"))
}

@MainActor
@Test func responseExtractionFindsFirstCodeFenceInsideExplanation() {
    #expect(AppState.stripCodeFences("结果如下：\n```swift\nstruct Feature {}\n```\n说明文字\n```swift\nstruct Other {}\n```") == "struct Feature {}")
}

@Test func originalPathHashesSelectFullDigestDirectionsAndDomains() {
    #expect(RefactorRules.directionIndex(path: "/project/App/Example.swift") == 0)
    #expect(RefactorRules.domainIndex(path: "/project/App/Example.swift") == 7)
    #expect(RefactorRules.directionIndex(path: "/project/App/Example.m") == 4)
    #expect(RefactorRules.domainIndex(path: "/project/App/Example.m") == 6)
}

@Test func protectionCollectsHeaderAccessorsAndSwiftPublicInterfaces() {
    let objc = SymbolProtection.declarations(code: """
    @property(nonatomic, getter=isReady) BOOL ready;
    - (void)fetchData:(id)value completion:(id)callback;
    """, extension: "h")
    #expect(objc.isSuperset(of: ["ready", "setReady", "isReady", "fetchData", "completion"]))
    let swift = SymbolProtection.declarations(code: """
    public final class AccountModel { public var userName: String = "" }
    @objc private func didTap() {}
    private func internalWork() {}
    """, extension: "swift")
    #expect(swift.isSuperset(of: ["AccountModel", "userName", "didTap"]))
    #expect(!swift.contains("internalWork"))
}

@Test func protectionCollectsInheritedSwiftExposureWithoutPrivateMembers() {
    let names = SymbolProtection.declarations(code: """
    public extension Feature {
        func exposed() {}
        private func hidden() {}
    }
    @objcMembers class Bridge {
        func callback() {}
        @nonobjc func nativeOnly() {}
        private func privateCallback() {}
    }
    func unrelated() {}
    """, extension: "swift")
    #expect(names.isSuperset(of: ["exposed", "callback"]))
    #expect(!names.contains("hidden"))
    #expect(!names.contains("nativeOnly"))
    #expect(!names.contains("privateCallback"))
    #expect(!names.contains("unrelated"))
}

@Test func scannersNeverProcessRetainedPodBackupSources() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("backup-scanner-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    let backup = root.appendingPathComponent(".confution-backups/source-0")
    try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
    try "class SavedSource {}".write(to: backup.appendingPathComponent("Saved.swift"), atomically: true, encoding: .utf8)
    try "class SavedDart {}".write(to: backup.appendingPathComponent("Saved.dart"), atomically: true, encoding: .utf8)
    try "class ActiveSource {}".write(to: root.appendingPathComponent("Active.swift"), atomically: true, encoding: .utf8)
    #expect(FileScanner.scanSourceFiles(root: root.path, blacklistRules: []).files.map(\.relativePath) == ["Active.swift"])
    #expect(FileScanner.scanDartFiles(root: root.path, blacklistRules: []).files.isEmpty)
}

@Test func originalNativeScannerMatchesExtensionCaseExactly() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("scan-case-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    for name in ["Active.swift", "Other.SWIFT", "Header.h"] {
        try "source".write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    #expect(FileScanner.scanSourceFiles(root: root.path, blacklistRules: []).files.map(\.relativePath) == ["Active.swift"])
}

@Test func unprotectedDirectoryUsesPathBoundaryAndThirdPartyHeadersStillProtect() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("rule-tests-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    for dir in ["Noise", "NoiseOther", "Pods/Dependency"] {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
    }
    try "public func ignoreThis() {}".write(to: root.appendingPathComponent("Noise/A.swift"), atomically: true, encoding: .utf8)
    try "public func keepThis() {}".write(to: root.appendingPathComponent("NoiseOther/B.swift"), atomically: true, encoding: .utf8)
    try "- (void)libraryCallback;".write(to: root.appendingPathComponent("Pods/Dependency/API.h"), atomically: true, encoding: .utf8)
    let result = SymbolProtection.collect(root: root.path, unprotectedDirectories: [root.appendingPathComponent("Noise").path])
    #expect(!result.identifiers.contains("ignoreThis"))
    #expect(result.identifiers.contains("keepThis"))
    #expect(result.identifiers.contains("libraryCallback"))
}

@Test func dartRulesKeepLifecycleSerializationAndPrivateNamingSeparate() {
    let prompt = RefactorRules.policy(path: "/project/lib/main.dart", symbols: ["build", "toJson"])
    #expect(prompt.contains("@override"))
    #expect(prompt.contains("@JsonKey"))
    #expect(prompt.contains("2~3"))
    #expect(!prompt.contains("方法数量至少翻倍"))
    #expect(prompt.contains("«U数字»"))
}

@Test func localAgentDeliveryHasOneOutputContractForWholeFilesAndFragments() {
    let file = SourceFileRef(relativePath: "Feature.swift", absolutePath: "/unused/Feature.swift", size: 0)
    for context in [nil, "extension Feature" as String?] {
        let reply = RefactorRules.prompt(file: file, code: "func run() {}", protection: SymbolProtection(),
            fragmentContext: context, delivery: .agentResponse)
        #expect(reply.contains("不要调用工具"))
        #expect(reply.contains("最终回复"))
        #expect(!reply.contains("将完整结果写回"))
        let edit = RefactorRules.prompt(file: file, code: "func run() {}", protection: SymbolProtection(),
            fragmentContext: context, delivery: .agentFileEdit)
        #expect(edit.contains("一次写回完整替换源码"))
        #expect(!edit.contains("仅输出完整代码"))
        #expect(!edit.contains("只返回一个"))
        if context != nil {
            #expect(reply.contains("不要更改片段外"))
            #expect(edit.contains("不更改片段外"))
        }
    }
}

@MainActor
@Test func refactorPromptIncludesOriginalSplitAndProtectionRules() {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    let prompt = state.buildRefactorPrompt(files: [
        SourceFileRef(relativePath: "Feature.swift", absolutePath: "/project/Feature.swift", size: 0)
    ])
    #expect(prompt.contains("8行"))
    #expect(prompt.contains("20行"))
    #expect(prompt.contains("2~4"))
    #expect(prompt.contains("4~8"))
    #expect(prompt.contains("getter"))
    #expect(prompt.contains("NSSelectorFromString"))
    #expect(prompt.contains("DEBUG"))
}

@MainActor
@Test func localAgentPlanDoesNotSilentlyOmitFilesAfter200() {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    let files = (0..<205).map {
        SourceFileRef(relativePath: "File\($0).swift", absolutePath: "/project/File\($0).swift", size: 0)
    }
    let prompt = state.buildRefactorPrompt(files: files)
    #expect(prompt.contains("File204.swift"))
}
