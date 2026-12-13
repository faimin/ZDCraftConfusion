import Foundation
import Testing
@testable import ConfutionApp

@Test func originalCommentRemovalPreservesQuotedCommentMarkers() {
    let input = #"let url = "https://example.test/a/*path*/"; // remove"# + "\n" +
        #"let text = @"a \" // still string"; /* remove */ let character = '/';"#
    #expect(OriginalCommentProcessor.removeComments(input) ==
        #"let url = "https://example.test/a/*path*/"; "# + "\n" +
        #"let text = @"a \" // still string";  let character = '/';"#)
}

@Test func originalCommentRemovalPreservesOnlyOptedInHeader() {
    let input = "/* Copyright Example */\n\n// body\nlet value = 1;\n/* MIT license */"
    #expect(OriginalCommentProcessor.removeComments(input) == "let value = 1;")
    #expect(OriginalCommentProcessor.removeComments(input, preserveCopyright: true) ==
        "/* Copyright Example */\n\nlet value = 1;")
    #expect(OriginalCommentProcessor.removeComments("// header\n/* Copyright Example */\nlet value = 1;", preserveCopyright: true) == "let value = 1;")
    #expect(OriginalCommentProcessor.removeComments("/* MIT License */\nlet value = 1;", preserveLicense: true) ==
        "/* MIT License */\n\nlet value = 1;")
}

@Test func originalURLProtectionUsesAnchorsAndRestoresExactSource() throws {
    let input = #"let a = @"https://private.test/api"; let b = "custom://unchanged"; let c = "HTTPS://private.test/two";"#
    var processor = OriginalSensitiveDataProcessor()
    let protected = processor.protect(input, filePath: "Fixture.m")
    #expect(protected == #"let a = @"«U2»"; let b = "custom://unchanged"; let c = "«U1»";"#)
    #expect(processor.restore(protected) == input)
    #expect(processor.mappings.count == 2)
    let repeated = processor.protect(#"@"https://private.test/api""#, filePath: "Other.m")
    #expect(repeated == #"@"«U2»""#)
    #expect(processor.mappings.count == 2)
}

@Test func originalURLProtectionLeavesFormattingVisible() {
    let input = #"[NSString stringWithFormat:@"https://private.test/api/%@/info", name]; let b = "https://plain.test/%@";"#
    var processor = OriginalSensitiveDataProcessor()
    let protected = processor.protect(input)
    #expect(protected == #"[NSString stringWithFormat:@"«U2»%@/info", name]; let b = "«U1»";"#)
    #expect(processor.restore(protected) == input)
}

@Test func originalURLProtectionCoversSwiftInterpolationAndDoesNotMaskOtherStrings() {
    let input = #"let url = URL(string: "app://private.test/item"); let message = "secret password"; let next = "https://private.test/\(item)/info";"#
    var processor = OriginalSensitiveDataProcessor()
    let protected = processor.protect(input)
    #expect(protected == #"let url = URL(string: "«U2»"); let message = "secret password"; let next = "«U1»\(item)/info";"#)
    #expect(processor.restore(protected) == input)
}

@Test func commentRemovalKeepsAdjacentTokensAndNestedSwiftComments() {
    #expect(OriginalCommentProcessor.removeComments("let/* comment */value = 1") == "let value = 1")
    #expect(OriginalCommentProcessor.removeComments("let a = 1/* outer /* inner */ still comment */+2") == "let a = 1 +2")
    #expect(OriginalCommentProcessor.removeComments("let a = 1/*first\nsecond\nthird*/+2") == "let a = 1\n\n+2")
}

@Test func commentRemovalPreservesRawAndMultilineSwiftStrings() {
    let raw = ##"let raw = #"quote \" // still literal /* literal */"#; // remove"##
    #expect(OriginalCommentProcessor.removeComments(raw) == ##"let raw = #"quote \" // still literal /* literal */"#;"##)
    let multiline = "let text = \"\"\"\n\" // string\n/* string */\n\"\"\"\n// remove\nlet a = 1"
    #expect(OriginalCommentProcessor.removeComments(multiline) == String(multiline.dropLast("// remove\nlet a = 1".count)) + "\nlet a = 1")
}

@Test func sensitiveAnchorsNeverConsumeExistingLiteralAnchors() {
    let input = #"let prior = "«U1» «U2»"; let url = "https://example.test";"#
    var processor = OriginalSensitiveDataProcessor()
    let protected = processor.protect(input)
    #expect(processor.restore(protected) == input)
    let another = #"let literal = "«U3»"; let url = "https://other.test";"#
    let next = processor.protect(another)
    #expect(processor.restore(next) == another)
}

@Test func commentRemovalPreservesCRLFBoundaries() {
    #expect(OriginalCommentProcessor.removeComments("let a = 1/*first\r\nsecond*/+2\r\n// remove\r\nlet b = 3") ==
            "let a = 1\r\n+2\r\n\r\nlet b = 3")
}

@MainActor
@Test func objectiveCPreprocessingEndsBlockCommentAtFirstCloser() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("comment-language-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("Feature.m")
    try Data("int a = 1; /* comment /* text */ int b = 2;".utf8).write(to: file)
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    state.buildSettings.performsBuildValidation = false
    await state.runPerFileRefactor(config: APIConfig(name: "fixture"), files: [
        .init(relativePath: "Feature.m", absolutePath: file.path, size: 0)
    ], root: root.path, returnsSource: true) { _, code, _ in code }
    #expect(state.candidates[file.path]?.contains("int b = 2;") == true)
}
