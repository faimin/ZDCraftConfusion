import Foundation
import Testing
@testable import ConfutionCore

struct InjectionSymbolFilterTests {
    @Test func defaultFiltersPreserveSupportedCompilerNameForms() async throws {
        let source = Data("""
        struct A {
            func chosen() -> Int { return 1 }
            func chosen(_ value: Int) -> Int { return value }
            func café() -> Int { return 3 }
        }
        infix operator <+>
        func <+>(lhs: Int, rhs: Int) -> Int { return lhs + rhs }
        """.utf8)
        let engine = SwiftBodyInjection()
        let omitted = try await engine.generate(source: source, relativePath: "A.swift", seed: 1, complexity: 1)
        let explicit = try await engine.generate(source: source, relativePath: "A.swift", seed: 1, complexity: 1,
            includingSymbols: [], excludingSymbols: [])
        #expect(omitted.replacement.replacement == explicit.replacement.replacement)
        #expect(String(decoding: omitted.replacement.replacement, as: UTF8.self)
            .components(separatedBy: "func ConfutionBodyInjected_").count == 5)
        // Escaped identifiers are outside the pre-existing standalone validator profile.
        await #expect(throws: SwiftInjectionError.invalidSyntax) {
            try await engine.generate(source: Data("func `repeat`() -> Int { return 2 }\n".utf8),
                relativePath: "Escaped.swift", seed: 1, complexity: 1)
        }
    }

    @Test func nestedDeclarationsAreFilteredIndependentlyOfEnclosingName() async throws {
        let source = Data("func outer() -> () -> Int { return { func inner() -> Int { return 7 }; return inner() } }\n".utf8)
        let engine = SwiftBodyInjection()
        let innerOnly = try await engine.generate(source: source, relativePath: "A.swift", seed: 1, complexity: 1,
            excludingSymbols: ["outer"])
        let innerText = String(decoding: innerOnly.replacement.replacement, as: UTF8.self)
        #expect(innerText.hasPrefix("func outer() -> () -> Int { return { func inner() -> Int {\nfunc ConfutionBodyInjected_"))
        #expect(innerText.components(separatedBy: "func ConfutionBodyInjected_").count == 2)
        let outerOnly = try await engine.generate(source: source, relativePath: "A.swift", seed: 1, complexity: 1,
            excludingSymbols: ["inner"])
        let outerText = String(decoding: outerOnly.replacement.replacement, as: UTF8.self)
        #expect(outerText.hasPrefix("func outer() -> () -> Int {\nfunc ConfutionBodyInjected_"))
        #expect(outerText.contains("func inner() -> Int { return 7 }"))
        #expect(outerText.components(separatedBy: "func ConfutionBodyInjected_").count == 2)
    }

    @Test func objectiveCMultiComponentSelectorSnapshotMatchingIsExact() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let source = "@interface A\n+ (int)send:(int)x to:(int)y;\n+ (int)keep;\n@end\n@implementation A\n+ (int)send:(int)x to:(int)y { return x + y; }\n+ (int)keep { return 9; }\n@end\n"
        try directory.write("A.m", source)
        let snapshot = try await ProjectScanner().scan(root: directory.url)
        let engine = ObjectiveCBodyInjection()
        let candidate = try await engine.generate(snapshot: snapshot, path: "A.m", seed: 1, complexity: 1,
            includingSymbols: ["send:to:"])
        let text = String(decoding: candidate.replacement.replacement, as: UTF8.self)
        #expect(text.components(separatedBy: "\nif (0) {").count == 2)
        #expect(text.contains("+ (int)keep { return 9; }"))
        for name in ["Send:to:", "send:"] {
            await #expect(throws: SwiftInjectionError.unsupportedInput) {
                try await engine.generate(snapshot: snapshot, path: "A.m", seed: 1, complexity: 1,
                    includingSymbols: [name])
            }
        }
        #expect(try String(contentsOf: directory.url.appendingPathComponent("A.m"), encoding: .utf8) == source)
    }

    @Test func snapshotForwardingFiltersOverloadsAcrossOwners() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let source = "struct A { func chosen() -> Int { return 1 }; func chosen(_ x: Int) -> Int { return x }; func keep() -> Int { return 2 } }\nstruct B { func chosen() -> Int { return 3 } }\n"
        try directory.write("A.swift", source)
        let snapshot = try await ProjectScanner().scan(root: directory.url)
        let candidate = try await SwiftBodyInjection().generate(snapshot: snapshot, path: "A.swift", seed: 1, complexity: 1,
            excludingSymbols: ["keep"])
        let text = String(decoding: candidate.replacement.replacement, as: UTF8.self)
        #expect(text.components(separatedBy: "func ConfutionBodyInjected_").count == 4)
        #expect(text.contains("func keep() -> Int { return 2 }"))
        #expect(try String(contentsOf: directory.url.appendingPathComponent("A.swift"), encoding: .utf8) == source)
    }

    @Test func swiftNamesFilterCompilerLocatedBodiesWithExclusionPriority() async throws {
        let source = Data("func chosen() -> Int { return 42 }\nfunc untouched() -> Int { return 9 }\n".utf8)
        let candidate = try await SwiftBodyInjection().generate(source: source, relativePath: "A.swift", seed: 1, complexity: 1,
            includingSymbols: ["chosen", "untouched"], excludingSymbols: ["untouched"])
        let text = String(decoding: candidate.replacement.replacement, as: UTF8.self)
        #expect(text.components(separatedBy: "func ConfutionBodyInjected_").count == 2)
        #expect(text.contains("func untouched() -> Int { return 9 }"))
        #expect(!text.contains("func chosen() -> Int { return 42 }"))
        for (included, excluded) in [(["missing"], [String]()), ([String](), ["chosen", "untouched"])] {
            await #expect(throws: SwiftInjectionError.unsupportedInput) {
                try await SwiftBodyInjection().generate(source: source, relativePath: "A.swift", seed: 1, complexity: 1,
                    includingSymbols: included, excludingSymbols: excluded)
            }
        }
    }

    @Test func objectiveCCompleteSelectorsFilterBodies() async throws {
        let source = Data("""
        @interface Engine
        - (int)chosen:(int)value;
        - (int)untouched;
        @end
        @implementation Engine
        - (int)chosen:(int)value { return value; }
        - (int)untouched { return 9; }
        @end
        """.utf8)
        let candidate = try await ObjectiveCBodyInjection().generate(source: source, relativePath: "A.m", seed: 1, complexity: 1,
            includingSymbols: ["chosen:", "untouched"], excludingSymbols: ["untouched"])
        let text = String(decoding: candidate.replacement.replacement, as: UTF8.self)
        #expect(text.components(separatedBy: "\nif (0) {").count == 2)
        #expect(text.components(separatedBy: "ConfutionOCBodyInjected_").count == 3)
        #expect(text.contains("- (int)untouched { return 9; }"))
        await #expect(throws: SwiftInjectionError.unsupportedInput) {
            try await ObjectiveCBodyInjection().generate(source: source, relativePath: "A.m", seed: 1, complexity: 1, includingSymbols: ["chosen"])
        }
    }

    @Test func malformedAndOverLimitNamesFailClosed() throws {
        for names in [[""], ["answer\r\n"], ["a*"], ["a/b"], [":a"], ["a::"], ["a:b"], [String(repeating: "a", count: 257)], Array(repeating: "a", count: 65)] {
            #expect(throws: SwiftInjectionError.self) { _ = try InjectionSymbolFilter(including: names, excluding: []) }
        }
        let filter = try InjectionSymbolFilter(including: ["answer:", "plain"], excluding: ["plain"])
        #expect(filter.accepts("answer:"))
        #expect(!filter.accepts("plain"))
        #expect(!filter.accepts("other"))
        #expect(throws: SwiftInjectionError.self) {
            _ = try InjectionSymbolFilter(including: Array(repeating: "a", count: 32), excluding: Array(repeating: "b", count: 33))
        }
        #expect(try InjectionSymbolFilter(including: [], excluding: []).accepts("anything"))
        #expect(try InjectionSymbolFilter(including: Array(repeating: "a", count: 32), excluding: Array(repeating: "b", count: 32)).accepts("a"))
        #expect(try InjectionSymbolFilter(including: [String(repeating: "a", count: 256)], excluding: []).accepts(String(repeating: "a", count: 256)))
        #expect(throws: SwiftInjectionError.self) { _ = try InjectionSymbolFilter(including: [], excluding: ["bad\r\n"]) }
        #expect(!filter.accepts("Answer:"))
    }
}
