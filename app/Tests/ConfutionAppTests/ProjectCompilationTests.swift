import Foundation
import Testing
@testable import ConfutionApp

@Test func dartValidationUsesAnalyzerAndRestoresOriginalWhenRejected() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("dart-validation-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let fileURL = root.appendingPathComponent("feature.dart")
    try "class Original {}".write(to: fileURL, atomically: true, encoding: .utf8)
    let analyzer = root.appendingPathComponent("dart-fixture")
    try """
    #!/bin/sh
    /bin/cat "$2" > observed.txt
    printf 'analysis failed' >&2
    exit 1
    """.write(to: analyzer, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: analyzer.path)
    let file = SourceFileRef(relativePath: "feature.dart", absolutePath: fileURL.path, size: 0)
    let compilation = ProjectCompilation(journalRoot: root.appendingPathComponent("journals"))
    let result = await compilation.validateDart(code: "class Candidate {}", file: file, root: root.path, executable: analyzer.path)
    #expect(!result.accepted)
    #expect(result.detail.contains("analysis failed"))
    #expect(try String(contentsOf: root.appendingPathComponent("observed.txt"), encoding: .utf8) == "class Candidate {}")
    #expect(try String(contentsOf: fileURL, encoding: .utf8) == "class Original {}")
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("journals").path) == [".lock"])
}

@Test func compilerAcceptedSwiftRawLiteralDoesNotFailApproximateDelimiterCheck() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("raw-validation-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let code = ##"let text = #"embedded " quotes and unmatched { [ ( are literal"#"##
    let file = SourceFileRef(relativePath: "feature.swift", absolutePath: root.appendingPathComponent("feature.swift").path, size: 0)
    let result = await RefactorValidation.validate(code: code, file: file, root: root.path,
        compiler: ProjectCompilation(journalRoot: root.appendingPathComponent("journals")))
    #expect(result.accepted, "\(result.detail)")
}

@Test func originalSchemePriorityExcludesPodAndHyphenSchemes() {
    #expect(ProjectCompilation.chooseScheme(["Pods-App", "App-Debug", "App"], project: "App") == "App")
    #expect(ProjectCompilation.chooseScheme(["Release", "Debug", "App"], project: "App") == "Debug")
    #expect(ProjectCompilation.chooseScheme(["Pods-App", "Feature-Debug", "Product"], project: "Other") == "Product")
    #expect(ProjectCompilation.chooseScheme([], project: "App") == "Debug")
}

@Test func projectCompilationTestsCandidateAndRestoresOriginalOnFailure() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("compile-rules-\(UUID())")
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory.appendingPathComponent("Fixture.xcodeproj"), withIntermediateDirectories: true)
    let source = directory.appendingPathComponent("Feature.m")
    try "original".write(to: source, atomically: true, encoding: .utf8)
    let builder = directory.appendingPathComponent("xcodebuild-fixture")
    try """
    #!/bin/sh
    case " $* " in
      *" -list "*) printf '%s' '{"project":{"schemes":["Fixture"]}}'; exit 0 ;;
    esac
    /bin/cat Feature.m > observed.txt
    printf '%s' 'compile fixture rejected' >&2
    exit 1
    """.write(to: builder, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: builder.path)
    let file = SourceFileRef(relativePath: "Feature.m", absolutePath: source.path, size: 0)
    let compilation = ProjectCompilation(journalRoot: directory.appendingPathComponent("journals"))
    let result = await compilation.validate(code: "candidate", file: file, root: directory.path, executable: builder.path)
    #expect(!result.accepted)
    #expect(result.detail.contains("compile fixture rejected"))
    #expect(try String(contentsOf: directory.appendingPathComponent("observed.txt"), encoding: .utf8) == "candidate")
    #expect(try String(contentsOf: source, encoding: .utf8) == "original")
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("journals").path) == [".lock"])
}

@Test func tokenizerUsesOriginalVocabularyForNativeAndChineseCode() {
    #expect(SourceTokenizer.shared.usesExactEncoding)
    #expect(SourceTokenizer.shared.count("") == 0)
    #expect(SourceTokenizer.shared.count("hello world") == 2)
    #expect(SourceTokenizer.shared.count("let x = 1\n") == 6)
    #expect(SourceTokenizer.shared.count("你好") == 1)
}
