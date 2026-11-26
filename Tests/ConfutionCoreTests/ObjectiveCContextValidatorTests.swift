import Foundation
import Testing
@testable import ConfutionCore

struct ObjectiveCContextValidatorTests {
    @Test func privateContextChecksHeaderAndEveryTranslationUnitWithoutWrites() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("A.h", "@interface Engine\n- (int)answer;\n@end\n")
        try directory.write("A.m", "#import \"A.h\"\n@implementation Engine\n- (int)answer { return 42; }\n@end\n")
        try directory.write("Use.m", "#import \"A.h\"\nint use(Engine *e) { return [e answer]; }\n")
        let snapshot = try await ProjectScanner().scan(root: directory.url)
        let candidates = try snapshot.files.map { file in
            let data = try Data(contentsOf: directory.url.appendingPathComponent(file.relativePath))
            return candidate(file, String(decoding: data, as: UTF8.self).replacingOccurrences(of: "answer", with: "mapped"))
        }
        let validator = ObjectiveCContextValidator()
        #expect(try await validator.validate(snapshot: snapshot, candidates: candidates) == .passed)
        let header = try #require(snapshot.files.first { $0.relativePath == "A.h" })
        let broken = candidate(header, "@interface Engine\n- (void)answer;\n@end\n")
        #expect(try await validator.validate(snapshot: snapshot, candidates: [broken]) == .failed)
        let caller = try #require(snapshot.files.first { $0.relativePath == "Use.m" })
        let brokenCaller = candidate(caller, "#import \"A.h\"\nint use(Engine *e) { return missing_identifier; }\n")
        #expect(try await validator.validate(snapshot: snapshot, candidates: [brokenCaller]) == .failed)
        for file in snapshot.files {
            #expect(FileDigest.sha256(try Data(contentsOf: directory.url.appendingPathComponent(file.relativePath))) == file.sha256)
        }
    }

    @Test func overlaysCannotExpandImportsOrForgeSnapshotBinding() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("A.h", "@interface A\n@end\n")
        try directory.write("A.m", "#import \"A.h\"\nint value(void) { return 1; }\n")
        let snapshot = try await ProjectScanner().scan(root: directory.url)
        let file = try #require(snapshot.files.first { $0.relativePath == "A.m" })
        let validator = ObjectiveCContextValidator()
        for source in ["#include <stdio.h>\n", "#import \"Missing.h\"\n", "int value(void) { return 2; }\n", "#define X 1\n", "#import \"A.h\"\n@import Foundation;\n", "#import \"A.h\"\n@\nimport Foundation;\n"] {
            await #expect(throws: SwiftSymbolError.self) {
                try await validator.validate(snapshot: snapshot, candidates: [candidate(file, source)])
            }
        }
        let valid = candidate(file, "#import \"A.h\"\nint value(void) { return 2; }\n")
        await #expect(throws: SwiftSymbolError.self) { try await validator.validate(snapshot: snapshot, candidates: [valid, valid]) }
        let forged = SourceFileSnapshot(relativePath: file.relativePath, byteCount: file.byteCount, sha256: String(repeating: "0", count: 64))
        await #expect(throws: SwiftSymbolError.self) {
            try await validator.validate(snapshot: snapshot, candidates: [candidate(forged, "int value;\n")])
        }
    }

    private func candidate(_ file: SourceFileSnapshot, _ text: String) -> RefactorCandidate {
        .init(replacement: .init(relativePath: file.relativePath, expectedOriginalSHA256: file.sha256, replacement: Data(text.utf8)),
              provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "fixture-v1"))
    }
}
