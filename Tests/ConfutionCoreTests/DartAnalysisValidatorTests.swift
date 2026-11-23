import Foundation
import Testing
@testable import ConfutionCore

struct DartAnalysisValidatorTests {
    @Test func isolatesAnalysisAndRefusesExternalDependencySurface() async throws {
        let dir = try TestDirectory()
        defer { dir.remove() }
        let marker = dir.url.appendingPathComponent("args")
        let runtime = try dir.write("dart", """
        #!/bin/sh
        printf '%s\\n' "$@" > '\(marker.path)'
        if [ "$1" != "analyze" ] || [ "$2" != "--fatal-infos" ]; then exit 8; fi
        if [ ! -f analysis_options.yaml ]; then exit 9; fi
        exit 0
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: runtime.path)
        let validator = DartAnalysisValidator(executable: runtime)
        func candidate(_ text: String) throws -> RefactorCandidate {
            try RefactorCandidate.extract(output: text, relativePath: "main.dart", originalSHA256: "fixture",
                provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        }
        let valid = try candidate("void main() { print(42); }")
        let result = try await validator.validate(valid)
        #expect(result.status == .passed)
        #expect(result.replacementSHA256 == FileDigest.sha256(valid.replacement.replacement))
        let args = try String(contentsOf: marker, encoding: .utf8).components(separatedBy: .newlines)
        #expect(!FileManager.default.fileExists(atPath: args[3]))
        try FileManager.default.removeItem(at: marker)
        for text in ["import 'package:external/a.dart';", "export 'other.dart';", "part 'a.dart';", "part of x;", "import 'dart:io';", "// ignore_for_file: invalid_assignment\nint x = 'bad';", "// ignore: invalid_assignment\nint x = 'bad';", "// @dart=2.9\nvoid main() {}"] {
            #expect(try await validator.validate(candidate(text)).status == .unsupported)
        }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }
}
