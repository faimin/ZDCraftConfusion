import Foundation
import Testing
@testable import ConfutionCore

struct SwiftBodyInjectionTests {
    @Test func compilerLocatedExplicitReturnBodyPreservesBehaviorAndRefusesImplicitReturn() async throws {
        let source = Data("func answer() -> Int { return 42 }\n".utf8)
        let candidate = try await SwiftBodyInjection().generate(source: source, relativePath: "A.swift", seed: 42, complexity: 2)
        #expect(String(decoding: candidate.replacement.replacement, as: UTF8.self).contains("return 42"))
        #expect(try await SwiftTypecheckValidator().validate(candidate).status == .passed)
        let directory = try TestDirectory()
        defer { directory.remove() }
        let file = try directory.write("Source.swift", String(decoding: candidate.replacement.replacement, as: UTF8.self))
        let main = try directory.write("main.swift", "print(answer())\n")
        let binary = directory.url.appendingPathComponent("program")
        let built = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["swiftc", file.path, main.path, "-o", binary.path], directory: directory.url, timeout: .seconds(60))
        #expect(built.exitCode == 0)
        #expect(try await OwnedProcessRunner.run(executable: binary, arguments: [], directory: directory.url).output == Data("42\n".utf8))
        await #expect(throws: (any Error).self) {
            try await SwiftBodyInjection().generate(source: Data("func answer() -> Int { 42 }\n".utf8), relativePath: "A.swift", seed: 42, complexity: 2)
        }
        for path in ["../A.swift", "/A.swift", "A//B.swift", "A\0.swift"] {
            await #expect(throws: (any Error).self) { try await SwiftBodyInjection().generate(source: source, relativePath: path, seed: 42, complexity: 1) }
        }
    }
}
