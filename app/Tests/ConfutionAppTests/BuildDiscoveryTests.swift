import Darwin
import Foundation
import Testing
@testable import ConfutionApp

private struct BuildFixture {
    let root: URL
    let source: URL
    init() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("build-discovery-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let physical = realpath(directory.path, nil)!
        root = URL(fileURLWithPath: String(cString: physical))
        free(physical)
        source = root.appendingPathComponent("Sources/Feature/File.swift")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "let original = 1\n".write(to: source, atomically: true, encoding: .utf8)
    }
    var compiler: ProjectCompilation { ProjectCompilation(journalRoot: root.appendingPathComponent("journals")) }
    var file: SourceFileRef { .init(relativePath: "File.swift", absolutePath: source.path, size: 0) }
    func directory(_ path: String) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
    }
    func executable(_ name: String, _ script: String) throws -> String {
        let url = root.appendingPathComponent(name)
        try ("#!/bin/sh\n" + script).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Test func buildDiscoveryFindsProjectAboveSelectedSourceFolder() throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    try fixture.directory("App.xcodeproj")
    let target = try ProjectCompilation.discover(file: fixture.file, root: fixture.source.deletingLastPathComponent().path)
    #expect(target?.projectPath == fixture.root.appendingPathComponent("App.xcodeproj").path)
    #expect(target?.workingDirectory == fixture.root.path)
}

@Test func buildDiscoveryFindsNestedProjectAndExcludesDependencies() throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    try fixture.directory("Client/App.xcodeproj")
    try fixture.directory("Pods/Dependency.xcodeproj")
    try fixture.directory("DerivedData/Generated.xcodeproj")
    let target = try ProjectCompilation.discover(file: fixture.file, root: fixture.root.path)
    #expect(target?.projectPath == fixture.root.appendingPathComponent("Client/App.xcodeproj").path)
}

@Test func buildDiscoveryRequiresExplicitChoiceForAmbiguousProjects() throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    try fixture.directory("A.xcodeproj")
    try fixture.directory("B.xcodeproj")
    #expect(throws: (any Error).self) {
        try ProjectCompilation.discover(file: fixture.file, root: fixture.root.path)
    }
    var settings = BuildValidationSettings()
    settings.projectPath = fixture.root.appendingPathComponent("B.xcodeproj").path
    #expect(try ProjectCompilation.discover(file: fixture.file, root: fixture.root.path, settings: settings)?.projectPath == settings.projectPath)
}

@Test func swiftPackageValidationActuallyBuildsCandidateAndRestoresSource() async throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    try "// fixture".write(to: fixture.root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
    let builder = try fixture.executable("swift-fixture", """
    /bin/cat Sources/Feature/File.swift > observed.txt
    printf '%s\\n' "$*" > arguments.txt
    exit 0
    """)
    var settings = BuildValidationSettings(); settings.requireBuild = true
    let result = await fixture.compiler.validate(code: "let candidate = 2\n", file: fixture.file,
        root: fixture.source.deletingLastPathComponent().path, executable: builder, settings: settings)
    #expect(result.accepted && result.buildVerified, "\(result.detail)")
    #expect(try String(contentsOf: fixture.root.appendingPathComponent("observed.txt"), encoding: .utf8) == "let candidate = 2\n")
    #expect(try String(contentsOf: fixture.root.appendingPathComponent("arguments.txt"), encoding: .utf8).contains("build"))
    #expect(try String(contentsOf: fixture.source, encoding: .utf8) == "let original = 1\n")
}

@Test func configuredBuildCommandRejectsFailureAndRestoresCandidate() async throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    var settings = BuildValidationSettings()
    settings.requireBuild = true
    settings.customCommand = "/bin/cat Sources/Feature/File.swift > observed.txt; printf 'fixture build rejected' >&2; exit 7"
    settings.workingDirectory = fixture.root.path
    let result = await fixture.compiler.validate(code: "let rejected = 2\n", file: fixture.file,
        root: fixture.root.path, settings: settings)
    #expect(!result.accepted && !result.buildVerified)
    #expect(result.detail.contains("fixture build rejected"))
    #expect(try String(contentsOf: fixture.root.appendingPathComponent("observed.txt"), encoding: .utf8) == "let rejected = 2\n")
    #expect(try String(contentsOf: fixture.source, encoding: .utf8) == "let original = 1\n")
}

@Test func missingBuildTargetIsNeverReportedAsVerified() async throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    var strict = BuildValidationSettings(); strict.requireBuild = true
    let rejected = await fixture.compiler.validate(code: "let candidate = 2", file: fixture.file,
        root: fixture.root.path, settings: strict)
    #expect(!rejected.accepted && !rejected.buildVerified)
    let preview = await fixture.compiler.validate(code: "let candidate = 2", file: fixture.file,
        root: fixture.root.path, settings: .init())
    #expect(preview.accepted && !preview.buildVerified)
    #expect(preview.detail.contains("未验证"))
}

@Test func xcodeBuildUsesDetectedMacDestinationAndExplicitScheme() async throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    try fixture.directory("Desktop.xcodeproj")
    let builder = try fixture.executable("xcodebuild-fixture", """
    case " $* " in
      *" -list "*) printf '%s' '{"project":{"schemes":["Desktop"]}}'; exit 0 ;;
      *" -showBuildSettings "*) printf '%s' '[{"buildSettings":{"SUPPORTED_PLATFORMS":"macosx","SDKROOT":"macosx"}}]'; exit 0 ;;
    esac
    printf '%s\\n' "$*" > arguments.txt
    /bin/cat Sources/Feature/File.swift > observed.txt
    exit 0
    """)
    var settings = BuildValidationSettings(); settings.requireBuild = true; settings.scheme = "Desktop"
    let result = await fixture.compiler.validate(code: "let candidate = 2", file: fixture.file,
        root: fixture.root.path, executable: builder, settings: settings)
    #expect(result.accepted && result.buildVerified, "\(result.detail)")
    let args = try String(contentsOf: fixture.root.appendingPathComponent("arguments.txt"), encoding: .utf8)
    #expect(args.contains("-scheme Desktop"))
    #expect(args.contains("-destination generic/platform=macOS"))
    #expect(!args.contains("iphonesimulator"))
}

@Test func batchBuildObservesAllCandidatesTogetherAndRestoresEveryOriginal() async throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    let second = fixture.root.appendingPathComponent("Sources/Feature/Second.swift")
    try "let originalSecond = 1".write(to: second, atomically: true, encoding: .utf8)
    var settings = BuildValidationSettings(); settings.requireBuild = true
    settings.workingDirectory = fixture.root.path
    settings.customCommand = "/bin/cat Sources/Feature/File.swift Sources/Feature/Second.swift > observed-batch.txt"
    let result = await fixture.compiler.validateCandidates(candidates: [
        fixture.source.path: "let candidateFirst = 2\n", second.path: "let candidateSecond = 3\n"
    ], root: fixture.root.path, settings: settings)
    #expect(result.accepted && result.buildVerified, "\(result.detail)")
    let observed = try String(contentsOf: fixture.root.appendingPathComponent("observed-batch.txt"), encoding: .utf8)
    #expect(observed.contains("candidateFirst") && observed.contains("candidateSecond"))
    #expect(try String(contentsOf: fixture.source, encoding: .utf8) == "let original = 1\n")
    #expect(try String(contentsOf: second, encoding: .utf8) == "let originalSecond = 1")
}

@Test func buildValidationPreservesUnrelatedExternalEditAndRejectsResult() async throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    var settings = BuildValidationSettings(); settings.requireBuild = true
    settings.workingDirectory = fixture.root.path
    settings.customCommand = "printf 'external edit' > Sources/Feature/File.swift"
    let result = await fixture.compiler.validate(code: "let candidate = 2", file: fixture.file,
        root: fixture.root.path, settings: settings)
    #expect(!result.accepted && !result.buildVerified)
    #expect(result.detail.contains("其他程序修改"))
    #expect(try String(contentsOf: fixture.source, encoding: .utf8) == "external edit")
}

@Test func cancellingBuildRestoresOriginalAndNeverAcceptsCandidate() async throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    var settings = BuildValidationSettings(); settings.requireBuild = true
    settings.workingDirectory = fixture.root.path
    settings.customCommand = "printf 'started' > started.txt; /bin/sleep 10"
    let immutable = settings
    let run = Task {
        await fixture.compiler.validate(code: "let candidate = 2", file: fixture.file,
            root: fixture.root.path, settings: immutable)
    }
    for _ in 0..<300 {
        if FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("started.txt").path) { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("started.txt").path))
    run.cancel()
    let result = await run.value
    #expect(!result.accepted && !result.buildVerified)
    #expect(try String(contentsOf: fixture.source, encoding: .utf8) == "let original = 1\n")
}

@Test func buildDiscoveryPrefersWorkspaceToPeerProjectButNotOtherWorkspaces() throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    try fixture.directory("App.xcodeproj/project.xcworkspace")
    try fixture.directory("App.xcworkspace")
    #expect(try ProjectCompilation.discover(file: fixture.file, root: fixture.root.path)?.kind == .workspace)
    try fixture.directory("Second.xcworkspace")
    #expect(throws: (any Error).self) {
        try ProjectCompilation.discover(file: fixture.file, root: fixture.root.path)
    }
}

@Test func nestedXcodeWorkspaceTakesPriorityOverPackageInSameDirectory() throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    try fixture.directory("Client/App.xcworkspace")
    try fixture.directory("Client/App.xcodeproj")
    try "// fixture".write(to: fixture.root.appendingPathComponent("Client/Package.swift"), atomically: true, encoding: .utf8)
    let target = try ProjectCompilation.discover(file: fixture.file, root: fixture.root.path)
    #expect(target?.kind == .workspace)
    #expect(target?.projectPath == fixture.root.appendingPathComponent("Client/App.xcworkspace").path)
}

@Test func customBuildCommandDefaultsToDiscoveredProjectDirectory() throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    try fixture.directory("App.xcodeproj")
    var settings = BuildValidationSettings(); settings.customCommand = "xcodebuild build"
    let target = try ProjectCompilation.discover(file: fixture.file,
        root: fixture.source.deletingLastPathComponent().path, settings: settings)
    #expect(target?.kind == .custom)
    #expect(target?.workingDirectory == fixture.root.path)
}

@Test func automaticBuildDiscoveryNeverBorrowsProjectAboveRepositoryBoundary() throws {
    let fixture = try BuildFixture(); defer { fixture.remove() }
    try fixture.directory("Foreign.xcodeproj")
    try fixture.directory("Sources/.git")
    #expect(try ProjectCompilation.discover(file: fixture.file, root: fixture.source.deletingLastPathComponent().path) == nil)
    try fixture.directory("Sources/Desktop/App.xcodeproj")
    #expect(try ProjectCompilation.discover(file: fixture.file, root: fixture.source.deletingLastPathComponent().path)?.projectPath == fixture.root.appendingPathComponent("Sources/Desktop/App.xcodeproj").path)
}
