import Foundation
import Testing
@testable import ConfutionCore

struct DartSyntaxValidatorTests {
    private func candidate(_ text: String, path: String = "lib/main.dart") throws -> RefactorCandidate {
        try RefactorCandidate.extract(output: text, relativePath: path, originalSHA256: "fixture",
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
    }

    @Test func explicitRuntimeChecksPrivateCopyWithNonWritingArguments() async throws {
        let dir = try TestDirectory()
        defer { dir.remove() }
        let marker = dir.url.appendingPathComponent("args")
        let runtime = try dir.write("dart", """
        #!/bin/sh
        printf '%s\\n' "$@" > '\(marker.path)'
        if [ "$1" != "format" ] || [ "$2" != "--output=none" ]; then exit 8; fi
        if [ "$3" != "--" ]; then exit 9; fi
        if /usr/bin/grep -q BROKEN "$4"; then exit 65; fi
        exit 0
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: runtime.path)
        let validator = DartSyntaxValidator(executable: runtime)
        let good = try candidate("void main() {}")
        let result = try await validator.validate(good)
        #expect(result.status == .passed)
        #expect(result.replacementSHA256 == FileDigest.sha256(good.replacement.replacement))
        let args = try String(contentsOf: marker, encoding: .utf8).components(separatedBy: .newlines)
        #expect(!FileManager.default.fileExists(atPath: args[3]))
        #expect(try await validator.validate(candidate("BROKEN")).status == .failed)
        #expect(try await validator.validate(candidate("struct A {}", path: "A.swift")).status == .unsupported)
        #expect(try await DartSyntaxValidator(executable: URL(fileURLWithPath: "/nonexistent/dart")).validate(good).status == .unavailable)
    }
}
