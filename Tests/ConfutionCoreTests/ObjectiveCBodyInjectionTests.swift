import Foundation
import Testing
@testable import ConfutionCore

struct ObjectiveCBodyInjectionTests {
    @Test func syntheticRuntimeOutputAndTransactionRestoreArePreserved() async throws {
        let project = try TestDirectory(), storage = try TestDirectory(), harness = try TestDirectory()
        defer { project.remove(); storage.remove(); harness.remove() }
        let source = try project.write("Engine.m", "@interface Engine\n+ (int)answer;\n@end\n@implementation Engine\n+ (int)answer { return 42; }\n@end\nint use(void) { return [Engine answer]; }\n")
        let original = try Data(contentsOf: source)
        let main = try harness.write("main.c", "#include <stdio.h>\nextern int use(void);\nint main(void) { printf(\"%d\\n\", use()); return 0; }\n")
        let binary = harness.url.appendingPathComponent("program")
        func output() async throws -> Data {
            let build = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
                arguments: ["clang", source.path, main.path, "-lobjc", "-o", binary.path], directory: harness.url, timeout: .seconds(90))
            #expect(build.exitCode == 0)
            let execution = try await OwnedProcessRunner.run(executable: binary, arguments: [], directory: harness.url)
            #expect(execution.exitCode == 0)
            return execution.output
        }
        #expect(try await output() == Data("42\n".utf8))
        let snapshot = try await ProjectScanner().scan(root: project.url)
        let candidate = try await ObjectiveCBodyInjection().generate(snapshot: snapshot, path: "Engine.m", seed: UInt64.max, complexity: 16)
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(.init(projectRoot: project.url, replacements: [candidate.replacement]))
        #expect(try await output() == Data("42\n".utf8))
        try await store.restore(transactionID: id)
        #expect(try Data(contentsOf: source) == original)
        try Data("changed".utf8).write(to: source)
        await #expect(throws: (any Error).self) {
            try await ObjectiveCBodyInjection().generate(snapshot: snapshot, path: "Engine.m", seed: 1, complexity: 1)
        }
    }

    @Test func compilerLocatedBodiesAreDeterministicAndPreserveOriginalBytes() async throws {
        let text = """
        // UTF-8 注释 { decoy }
        @interface Sample
        + (int)answer;
        - (int)add:(int)x;
        @end
        @implementation Sample
        + (int)answer { return 42; }
        - (int)add:(int)x { return x + 1; }
        @end
        int untouched(void) { return 7; }
        """
        let source = Data(text.utf8)
        let engine = ObjectiveCBodyInjection()
        let first = try await engine.generate(source: source, relativePath: "nested/A.m", seed: 42, complexity: 2)
        let second = try await engine.generate(source: source, relativePath: "nested/A.m", seed: 42, complexity: 2)
        #expect(first.replacement.replacement == second.replacement.replacement)
        let output = String(decoding: first.replacement.replacement, as: UTF8.self)
        #expect(output.components(separatedBy: "if (0) {").count == 3)
        #expect(output.contains("int untouched(void) { return 7; }"))
        let stripped = output.replacingOccurrences(of: "\nif \\(0\\) \\{[^}]*\\}\n", with: "", options: .regularExpression)
        #expect(stripped == text)
        #expect(first.replacement.expectedOriginalSHA256 == FileDigest.sha256(source))
        #expect(try await ObjectiveCSyntaxValidator().validate(first).status == .passed)
        await #expect(throws: (any Error).self) {
            try await engine.generate(source: first.replacement.replacement, relativePath: "A.m", seed: 42, complexity: 1)
        }
    }

    @Test func unsupportedInputsNeverProduceCandidates() async throws {
        let engine = ObjectiveCBodyInjection()
        for text in ["int answer(void) { return 42; }", "#include <stdio.h>", "@implementation Broken {", "@interface A\n- (int)x;\n@end"] {
            await #expect(throws: (any Error).self) {
                try await engine.generate(source: Data(text.utf8), relativePath: "A.m", seed: 1, complexity: 1)
            }
        }
        for path in ["../A.m", "/A.m", "A.mm", "a//A.m", "A\0.m"] {
            await #expect(throws: (any Error).self) {
                try await engine.generate(source: Data("@interface A\n+ (int)x;\n@end\n@implementation A\n+ (int)x { return 1; }\n@end\n".utf8), relativePath: path, seed: 1, complexity: 1)
            }
        }
    }

    @Test func inputAndMethodCountBoundariesFailClosed() async throws {
        let engine = ObjectiveCBodyInjection()
        func fixture(_ count: Int) -> Data {
            let declarations = (0..<count).map { "+ (int)m\($0);" }.joined(separator: "\n")
            let bodies = (0..<count).map { "+ (int)m\($0) { return \($0); }" }.joined(separator: "\n")
            return Data("@interface A\n\(declarations)\n@end\n@implementation A\n\(bodies)\n@end\n".utf8)
        }
        let valid = fixture(1)
        for complexity in [0, 17] {
            await #expect(throws: SwiftInjectionError.unsupportedInput) {
                try await engine.generate(source: valid, relativePath: "A.m", seed: 1, complexity: complexity)
            }
        }
        await #expect(throws: SwiftInjectionError.unsupportedInput) {
            try await engine.generate(source: Data([0xff]), relativePath: "A.m", seed: 1, complexity: 1)
        }
        await #expect(throws: SwiftInjectionError.unsupportedInput) {
            try await engine.generate(source: Data(repeating: 32, count: 1_000_001), relativePath: "A.m", seed: 1, complexity: 1)
        }
        let accepted = try await engine.generate(source: fixture(100), relativePath: "A.m", seed: 1, complexity: 1)
        #expect(String(decoding: accepted.replacement.replacement, as: UTF8.self).components(separatedBy: "if (0) {").count == 101)
        await #expect(throws: SwiftInjectionError.unsupportedInput) {
            try await engine.generate(source: fixture(101), relativePath: "A.m", seed: 1, complexity: 1)
        }
        var padded = fixture(100)
        padded.append(Data(repeating: 32, count: 1_000_000 - padded.count))
        await #expect(throws: CandidateError.outputLimit) {
            try await engine.generate(source: padded, relativePath: "A.m", seed: 1, complexity: 16)
        }
    }
}
