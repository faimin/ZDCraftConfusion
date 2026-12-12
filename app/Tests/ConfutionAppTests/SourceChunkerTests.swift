import Foundation
import Testing
@testable import ConfutionApp

@Test func sourceChunksPreserveDartPreambleAndMergeInOriginalOrder() throws {
    let code = "import 'x.dart';\nclass First { void work() {} }\nclass Second { void work() {} }\n"
    let chunks = try SourceChunker.split(code: code, path: "lib/example.dart", tokenLimit: 18)
    #expect(chunks.count == 2)
    #expect(chunks[0].code.contains("class First"))
    #expect(!chunks[0].code.contains("import"))
    #expect(try SourceChunker.merge(original: code, chunks: chunks, replacements: chunks.map(\.code)) == code)
    let changed = chunks.map { $0.code.replacingOccurrences(of: "void work() {}", with: "void work() { final x = 1; }") }
    let result = try SourceChunker.merge(original: code, chunks: chunks, replacements: changed)
    #expect(result.hasPrefix("import 'x.dart';\n"))
    #expect(result.components(separatedBy: "class First").count == 2)
    #expect(result.components(separatedBy: "class Second").count == 2)
}

@Test func sourceChunksUseSwiftUTF8OffsetsWithoutBreakingEnclosingType() throws {
    let code = "// 中文\nstruct Feature {\nfunc first() {}\nfunc second() {}\n}\n"
    let first = "func first() {}", second = "func second() {}"
    let firstOffset = code.utf8.distance(from: code.utf8.startIndex, to: code.range(of: first)!.lowerBound.samePosition(in: code.utf8)!)
    let secondOffset = code.utf8.distance(from: code.utf8.startIndex, to: code.range(of: second)!.lowerBound.samePosition(in: code.utf8)!)
    let structure: [String: Any] = ["key.substructure": [["key.kind": "source.lang.swift.decl.struct", "key.offset": 10, "key.length": code.utf8.count - 10, "key.name": "Feature", "key.substructure": [
        ["key.kind": "source.lang.swift.decl.function.method.instance", "key.offset": firstOffset, "key.length": first.utf8.count, "key.name": "first()"],
        ["key.kind": "source.lang.swift.decl.function.method.instance", "key.offset": secondOffset, "key.length": second.utf8.count, "key.name": "second()"]
    ]]]]
    let chunks = try SourceChunker.split(code: code, path: "Feature.swift", tokenLimit: 8, swiftStructure: structure)
    #expect(chunks.count == 2)
    #expect(chunks[0].context.contains("Feature"))
    #expect(try SourceChunker.merge(original: code, chunks: chunks, replacements: [first, second]) == code)
}

@Test func sourceChunksDoNotTreatQuotedObjCMethodsAsBoundaries() throws {
    let code = "@implementation Feature\n- (void)first { NSString *x = @\"fake } - (void)bogus {\"; }\n- (void)second {}\n@end\n"
    let chunks = try SourceChunker.split(code: code, path: "Feature.m", tokenLimit: 28)
    #expect(chunks.count == 2)
    #expect(chunks[0].code.contains("NSString"))
    #expect(try SourceChunker.merge(original: code, chunks: chunks, replacements: chunks.map(\.code)) == code)
}

@Test func sourceChunksRejectUnsplittableOversizedDeclarationRatherThanTruncate() {
    #expect(throws: (any Error).self) {
        try SourceChunker.split(code: "class Feature { final text = '\(String(repeating: "long token ", count: 100))'; }", path: "feature.dart", tokenLimit: 20)
    }
}
