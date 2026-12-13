import Foundation
import Testing
@testable import ConfutionApp

private func makeTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("confution-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func stegoRoundTrip() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let source = dir.appendingPathComponent("payload.bin")
    let original = Data("hello stego world 这是测试数据".utf8)
    try original.write(to: source)

    let prepared = try StegoCore.preparePayload(sourcePath: source.path, key: "test-key-123", compress: true, encrypt: true)
    #expect(prepared.sha256 == StegoCore.sha256Hex(of: original))
    #expect(prepared.originalSize == original.count)

    let chunks = StegoCore.splitData(prepared.data, chunkSize: 16)
    #expect(chunks.count > 1)
    #expect(chunks.map { $0.id } == Array(0..<chunks.count))

    let carriers = ["/tmp/carrier-a.bin", "/tmp/carrier-b.bin"]
    let allocation = StegoCore.allocate(chunks: chunks, to: carriers)
    // even round-robin: chunk i goes to carriers[i % count]
    for (index, chunk) in chunks.enumerated() {
        let owner = carriers[index % carriers.count]
        #expect(allocation[owner]?.contains(where: { $0.id == chunk.id }) == true)
    }

    // carrier payload format: marker + BE32 total + BE16 count + entries + CRC32
    let payload = try StegoCore.carrierPayload(totalChunks: chunks.count, chunks: chunks)
    let payloadBytes = [UInt8](payload)
    #expect(Array(payloadBytes[0..<8]) == ConfutionConstants.stegoMarker)
    #expect(Int(StegoCore.readBE32(payloadBytes, at: 8)) == chunks.count)

    let carrierData = Data([0x01, 0x02]) + payload
    let extracted = try StegoCore.extractChunks(from: carrierData)
    #expect(extracted.total == chunks.count)
    #expect(extracted.chunks.count == chunks.count)

    let restored = try StegoCore.reassemble(
        chunks: extracted.chunks, key: "test-key-123", decompress: true, decrypt: true)
    #expect(restored == original)
}

@Test func xorIsSymmetric() {
    let data = Data("secret".utf8)
    let encrypted = StegoCore.xorCrypt(data: data, key: "k")
    #expect(encrypted != data)
    #expect(StegoCore.xorCrypt(data: encrypted, key: "k") == data)
}

@Test func scannerAppliesBlacklistAndExtensions() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("Sub/build"), withIntermediateDirectories: true)
    try "code".write(to: dir.appendingPathComponent("A.swift"), atomically: true, encoding: .utf8)
    try "code".write(to: dir.appendingPathComponent("B.m"), atomically: true, encoding: .utf8)
    try "code".write(to: dir.appendingPathComponent("C.txt"), atomically: true, encoding: .utf8)
    try "code".write(to: dir.appendingPathComponent("Sub/build/D.swift"), atomically: true, encoding: .utf8)

    let result = FileScanner.scanSourceFiles(root: dir.path, blacklistRules: ConfutionConstants.defaultBlacklistRules)
    #expect(result.files.map(\.relativePath).sorted() == ["A.swift", "B.m"])
    #expect(result.filtered == 1)
}

@Test func dartScannerSkipsGenerated() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("lib"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("build"), withIntermediateDirectories: true)
    try "class Foo {}".write(to: dir.appendingPathComponent("lib/a.dart"), atomically: true, encoding: .utf8)
    try "// generated\nclass Bar {}".write(to: dir.appendingPathComponent("lib/b.g.dart"), atomically: true, encoding: .utf8)
    try "import 'x.dart';\nclass Baz {}".write(to: dir.appendingPathComponent("lib/c.dart"), atomically: true, encoding: .utf8)
    try "class Qux {}".write(to: dir.appendingPathComponent("build/d.dart"), atomically: true, encoding: .utf8)

    let result = FileScanner.scanDartFiles(root: dir.path, blacklistRules: [])
    #expect(result.files.map(\.relativePath) == ["lib/a.dart"])
}

@Test func podSmartNames() {
    #expect(PodScanner.smartName(for: "LMKit", strategy: "添加前缀", parameter: "MC") == "MCLMKit")
    #expect(PodScanner.smartName(for: "LMKit", strategy: "添加后缀", parameter: "Module") == "LMKitModule")
    #expect(PodScanner.smartName(for: "LMKit", strategy: "替换部分字符", parameter: "LM->MC") == "MCKit")
}

@Test func ocSafeReplaceWholeWords() {
    let text = "- (void)doWork { [self doWorkNow]; }"
    let replaced = OCMethodScanner.safeReplace(in: text, original: "doWork", replacement: "method1")
    #expect(replaced == "- (void)method1 { [self doWorkNow]; }")
}

@Test func ocExtractorUsesOriginalPatternsAndFilters() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("A.m")
    try "- (void)fetchData { }\n- (void)handleTap:(id)sender { }\n- (void)initStuff {}".write(to: file, atomically: true, encoding: .utf8)
    let methods = OCMethodScanner.extractMethodNames(
        files: [SourceFileRef(relativePath: "A.m", absolutePath: file.path, size: 0)],
        filterPrefixes: ["init"])
    #expect(methods.contains("fetchData"))
    #expect(methods.contains("handleTap")) // @selector pattern captures the selector name
    #expect(methods.contains("initStuff") == false)
}

@Test func injectionRespectsRatioAndFilters() {
    let text = """
    - (void)alphaMethod {
        int a = 1;
    }
    - (void)betaMethod {
        int b = 2;
    }
    - (NSString *)description {
        return @"x";
    }
    """
    var settings = CodeInjector.Settings()
    settings.ratio = 100
    settings.complexity = 3
    settings.position = "方法开始"
    settings.randomized = false
    let (newText, injected, total) = CodeInjector.inject(into: text, settings: settings, seed: 7)
    #expect(total == 3)
    #expect(injected == 2) // description filtered by default patterns
    #expect(newText.contains("cfq_"))
}

@Test func injectionFlatteningOnlyAtComplexity4Plus() {
    var settings = CodeInjector.Settings()
    settings.complexity = 3
    settings.flatten = true
    let low = CodeInjector.snippet(settings: settings, methodIndex: 1, seed: 3)
    #expect(!low.contains("switch"))
    settings.complexity = 4
    let high = CodeInjector.snippet(settings: settings, methodIndex: 1, seed: 3)
    #expect(high.contains("switch"))
}

@Test func swiftNameGenerationAndSystemFilter() {
    let name = SwiftClassScanner.generatedName(for: "SomeLongClassName", prefix: "MC", seed: 42)
    #expect(name.hasPrefix("MC"))
    #expect(name != "SomeLongClassName")
    #expect(SwiftClassScanner.isSystemClass("UIViewController"))
    #expect(!SwiftClassScanner.isSystemClass("SomeLongClassName"))
}

@Test func agentDiscoveryFindsInstalledCLIs() {
    let agents = AgentDiscovery.detect()
    #expect(agents.count == AgentDiscovery.catalog.count)
    #expect(agents.count > 5) // catalog covers more than the original five candidates
    #expect(agents.contains { $0.name == "Aider" })
    #expect(agents.contains { $0.name == "Qwen Code" })
    let codex = agents.first { $0.name == "Codex" }
    let opencode = agents.first { $0.name == "OpenCode" }
    // On the development machine both CLIs are installed; assertions stay
    // conditional so the suite also passes on machines without them.
    if let codex, FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/codex") {
        #expect(codex.isInstalled)
        #expect(codex.transportDescription.contains("codex exec") || codex.adapterPath != nil)
    }
    if let opencode, opencode.isInstalled {
        #expect(opencode.acpArguments == ["acp"])
    }
}

@Test func agentDiscoveryUsesInjectedFinderAndCatalogTransports() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let fake = dir.appendingPathComponent("opencode")
    try Data().write(to: fake)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
    let found = ProcessRunner.which("opencode", inDirectories: [dir.path])
    #expect(found == fake.path)
    #expect(ProcessRunner.which("definitely-not-an-agent-xyz", inDirectories: [dir.path]) == nil)

    let agents = AgentDiscovery.detect { name in
        name == "opencode" ? fake.path : nil
    }
    let opencode = agents.first { $0.name == "OpenCode" }
    #expect(opencode?.isInstalled == true)
    #expect(opencode?.hasTransport == true)
    let aider = agents.first { $0.name == "Aider" }
    #expect(aider?.isInstalled == false)
    #expect(aider?.statusText.contains("未检测到") == true)
    #expect(aider?.installHint.isEmpty == false)
    // Detected-only agents (no confirmed ACP/exec transport) must say so
    // instead of launching a bare binary with no arguments.
    let amp = DetectedAgent(name: "Amp", cliPath: "/x/amp", adapterPath: nil,
                            acpArguments: [], execKind: nil, installHint: "hint")
    #expect(amp.isInstalled)
    #expect(!amp.hasTransport)
    #expect(amp.transportDescription.contains("仅检测到"))
}

@Test func discoveryDirectoriesExpandVersionManagerGlobs() throws {
    let home = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: home) }
    let nvmBin = home.appendingPathComponent(".nvm/versions/node/v22.0.0/bin")
    try FileManager.default.createDirectory(at: nvmBin, withIntermediateDirectories: true)
    let dirs = ProcessRunner.expandedDiscoveryDirectories(home: home.path, pathValue: "/usr/bin:/bin")
    #expect(dirs.contains(nvmBin.path))
    #expect(dirs.contains("/usr/bin"))
    #expect(dirs.contains("/opt/homebrew/bin"))
    #expect(Set(dirs).count == dirs.count) // de-duplicated
}

@MainActor
@Test func redetectAgentsReportsSummaryAndSelectsInstalled() async {
    let state = AppState(detectAgents: false)
    state.redetectAgents()
    #expect(!state.agents.isEmpty)
    #expect(state.agentsLastDetectedAt != nil)
    #expect(state.agentsStatusText.contains("已安装"))
    if let firstInstalled = state.agents.first(where: { $0.isInstalled }) {
        #expect(state.selectedAgentName == firstInstalled.name)
    }
    // Version probing fills in asynchronously and always clears the flag.
    await state.probeAgentVersions()
    #expect(state.agentsDetecting == false)
}

@Test func commandSplitting() {
    #expect(AgentDiscovery.splitCommand("/path/to/agent acp --flag \"two words\"") == ["/path/to/agent", "acp", "--flag", "two words"])
}

@MainActor
@Test func themeModeDefaultsToDarkAndPersistsChoice() {
    let suite = "confution-tests-theme-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    // Original default_config theme is "dark".
    let fresh = AppState(detectAgents: false, themeStore: defaults)
    #expect(fresh.themeMode == .dark)
    #expect(fresh.themeMode.colorScheme == .dark)

    fresh.setThemeMode(.light)
    #expect(fresh.themeMode == .light)
    #expect(fresh.themeMode.colorScheme == .light)
    #expect(defaults.string(forKey: AppState.themeDefaultsKey) == "light")

    // A new state over the same store restores the saved choice.
    let restored = AppState(detectAgents: false, themeStore: defaults)
    #expect(restored.themeMode == .light)

    // Screenshot-style override must not persist.
    restored.setThemeMode(.dark, persist: false)
    #expect(restored.themeMode == .dark)
    #expect(defaults.string(forKey: AppState.themeDefaultsKey) == "light")

    // Follow-system carries no forced scheme.
    #expect(AppThemeMode.system.colorScheme == nil)
    #expect(AppThemeMode.allCases == [.dark, .light, .system])
}

@MainActor
@Test func quickThemeToggleFlipsExplicitScheme() {
    let suite = "confution-tests-theme-toggle-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let state = AppState(detectAgents: false, themeStore: defaults)

    state.toggleThemeQuick(currentIsLight: false) // on screen dark -> light
    #expect(state.themeMode == .light)
    state.toggleThemeQuick(currentIsLight: true)  // on screen light -> dark
    #expect(state.themeMode == .dark)
}
