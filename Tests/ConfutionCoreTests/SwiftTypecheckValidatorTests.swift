import Foundation
import Testing
@testable import ConfutionCore

extension SwiftSyntaxValidatorTests {
    private func typecheckCandidate(_ text: String, path: String = "A.swift") throws -> RefactorCandidate {
        try RefactorCandidate.extract(output: text, relativePath: path, originalSHA256: "original",
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
    }

    @Test func realCompilerRejectsTypeMismatchThatParserAccepts() async throws {
        let valid = try typecheckCandidate("struct Valid { let count: Int = 42 }\n")
        let result = try await SwiftTypecheckValidator().validate(valid)
        #expect(result.status == .passed, "Actual status: \(result.status)")
        #expect(result.replacementSHA256 == FileDigest.sha256(valid.replacement.replacement))
        let invalid = try typecheckCandidate("let count: Int = \"not an integer\"\n")
        #expect(try await SwiftSyntaxValidator().validate(invalid).status == .passed)
        #expect(try await SwiftTypecheckValidator().validate(invalid).status == .failed)
    }

    @Test func rejectsDependencyAndMacroSurfaceWithoutLaunchingCompiler() async throws {
        let missing = SwiftTypecheckValidator(executable: URL(fileURLWithPath: "/nonexistent/compiler"))
        for source in ["import Foundation\nstruct A {}", "@Observable class A {}", "let x = #externalMacro(module: \"P\", type: \"X\")", "// import Foundation\nstruct A {}"] {
            #expect(try await missing.validate(typecheckCandidate(source)).status == .unsupported)
        }
        #expect(try await missing.validate(typecheckCandidate("struct A {}", path: "A.dart")).status == .unsupported)
        #expect(try await missing.validate(typecheckCandidate("struct A {}" )).status == .unavailable)
    }

    @Test func cancellationAndSizeBoundAreNotPasses() async throws {
        let item = try typecheckCandidate("struct A {}")
        await #expect(throws: CandidateError.self) { try await SwiftTypecheckValidator(maxInputBytes: 2).validate(item) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await SwiftTypecheckValidator().validate(item)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func typecheckTimeoutReapsProcessAndRemovesPrivateCache() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let marker = directory.url.appendingPathComponent("started")
        let executable = try directory.write("compiler", """
        #!/bin/sh
        if [ "$2" = "--version" ]; then exit 0; fi
        if [ "$1" = "--sdk" ]; then printf '%s\\n' '\(directory.url.path)'; exit 0; fi
        /bin/mkdir ModuleCache
        printf 'cache' > ModuleCache/cache
        printf '%s\\n%s\\n' "$$" "$PWD" > '\(marker.path)'
        exec /bin/sleep 10
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let result = try await SwiftTypecheckValidator(executable: executable, timeout: .seconds(1)).validate(typecheckCandidate("struct A {}"))
        #expect(result.status == .timedOut)
        let lines = try String(contentsOf: marker, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(lines.count == 2)
        #expect(kill(Int32(lines[0])!, 0) == -1)
        #expect(!FileManager.default.fileExists(atPath: lines[1]))
    }
}
