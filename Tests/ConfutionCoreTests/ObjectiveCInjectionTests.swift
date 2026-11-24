import Foundation
import Testing
@testable import ConfutionCore

struct ObjectiveCInjectionTests {
    @Test func deterministicClangCheckedAppendPreservesOriginalAndRejectsRepeat() async throws {
        let original = Data("int answer(void) { return 42; }\n".utf8)
        let engine = ObjectiveCInjection()
        let first = try await engine.generate(source: original, relativePath: "A.m", seed: 42, complexity: 2)
        let second = try await engine.generate(source: original, relativePath: "A.m", seed: 42, complexity: 2)
        #expect(first.replacement.replacement == second.replacement.replacement)
        #expect(first.replacement.replacement.starts(with: original))
        #expect(try await ObjectiveCSyntaxValidator().validate(first).status == .passed)
        await #expect(throws: (any Error).self) { try await engine.generate(source: first.replacement.replacement, relativePath: "A.m", seed: 42, complexity: 2) }
        await #expect(throws: (any Error).self) { try await engine.generate(source: Data("%:include <stddef.h>".utf8), relativePath: "A.m", seed: 42, complexity: 1) }
    }
}
