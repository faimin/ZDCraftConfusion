import Foundation
import Testing
@testable import ConfutionCore

struct ObjectiveCSourceManifestTests {
    @Test func aggregateBudgetAndSymlinkInputsAreRefused() throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let content = String(repeating: " ", count: 1_048_576)
        var paths: [String] = []
        for index in 0..<9 {
            let path = "File\(index).m"
            try directory.write(path, content)
            paths.append(path)
        }
        #expect(throws: SwiftSymbolError.self) { _ = try ObjectiveCSourceManifest(snapshot: snapshot(directory, paths)) }
        let target = try directory.write("Target.m", "int answer(void) { return 42; }\n")
        try FileManager.default.createSymbolicLink(at: directory.url.appendingPathComponent("Link.m"), withDestinationURL: target)
        #expect(throws: ChangeError.self) { _ = try ObjectiveCSourceManifest(snapshot: snapshot(directory, ["Link.m"])) }
        let original = try snapshot(directory, ["Target.m"])
        let file = try #require(original.files.first)
        let alias = SourceFileSnapshot(relativePath: "target.m", byteCount: file.byteCount, sha256: file.sha256)
        #expect(throws: SwiftSymbolError.self) {
            _ = try ObjectiveCSourceManifest(snapshot: .init(root: directory.url, files: [file, alias], skippedPaths: []))
        }
    }

    @Test func rootReplacementAndSnapshotSizeMismatchCannotReuseManifest() throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("Project/A.m", "int answer(void) { return 42; }\n")
        let root = directory.url.appendingPathComponent("Project")
        let data = try Data(contentsOf: root.appendingPathComponent("A.m"))
        let file = SourceFileSnapshot(relativePath: "A.m", byteCount: data.count, sha256: FileDigest.sha256(data))
        let manifest = try ObjectiveCSourceManifest(snapshot: .init(root: root, files: [file], skippedPaths: []))
        let wrongSize = SourceFileSnapshot(relativePath: "A.m", byteCount: data.count + 1, sha256: file.sha256)
        #expect(throws: ChangeError.self) { _ = try ObjectiveCSourceManifest(snapshot: .init(root: root, files: [wrongSize], skippedPaths: [])) }
        let tooLarge = SourceFileSnapshot(relativePath: "A.m", byteCount: 1_048_577, sha256: file.sha256)
        #expect(throws: SwiftSymbolError.self) { _ = try ObjectiveCSourceManifest(snapshot: .init(root: root, files: [tooLarge], skippedPaths: [])) }
        #expect(throws: SwiftSymbolError.self) { _ = try ObjectiveCSourceManifest(snapshot: .init(root: root, files: [file], skippedPaths: ["hidden.h"])) }
        try FileManager.default.moveItem(at: root, to: directory.url.appendingPathComponent("Original"))
        try directory.write("Project/A.m", String(decoding: data, as: UTF8.self))
        #expect(throws: ChangeError.self) { try manifest.recheck() }
    }

    @Test func sharedHeaderIsFrozenAndImportsBlankedWithoutChangingOffsets() throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("Headers/A.h", "@interface A\n- (int)answer;\n@end\n")
        let source = "#import \"Headers/A.h\"\n@implementation A\n- (int)answer { return 42; }\n@end\n"
        try directory.write("A.m", source)
        try directory.write("B.m", "#import \"Headers/A.h\"\nint use(A *a) { return [a answer]; }\n")
        let manifest = try ObjectiveCSourceManifest(snapshot: snapshot(directory, ["B.m", "Headers/A.h", "A.m"]))
        #expect(manifest.files.map(\.relativePath) == ["A.m", "B.m", "Headers/A.h"])
        let file = try #require(manifest.files.first)
        #expect(file.original == Data(source.utf8))
        #expect(file.analysisSource.count == file.original.count)
        #expect(String(decoding: file.analysisSource, as: UTF8.self).hasSuffix("\n@implementation A\n- (int)answer { return 42; }\n@end\n"))
        #expect(file.imports == ["Headers/A.h"])
        try manifest.recheck()
        #expect(try Data(contentsOf: directory.url.appendingPathComponent("A.m")) == Data(source.utf8))
        try directory.write("Headers/A.h", "// changed\n")
        #expect(throws: ChangeError.self) { try manifest.recheck() }
    }

    @Test func externalUnknownAmbiguousAndCyclicInputsAreRefused() throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        for directive in ["#include <stdio.h>", "#import <A.h>", "#import \"../A.h\"", "#import \"/A.h\"", "#import \"Missing.h\"", " #import \"A.h\"", "#define X 1", "%:include <stdio.h>", "??=include <stdio.h>", "#import \"A.h\" // trailing"] {
            try directory.write("A.m", directive + "\n")
            try directory.write("A.h", "@interface A\n@end\n")
            #expect(throws: SwiftSymbolError.self) {
                _ = try ObjectiveCSourceManifest(snapshot: snapshot(directory, ["A.m", "A.h"]))
            }
        }
        try directory.write("A.m", "#import \"A.h\"\n")
        try directory.write("A.h", "#import \"B.h\"\n")
        try directory.write("B.h", "#import \"A.h\"\n")
        #expect(throws: SwiftSymbolError.self) { _ = try ObjectiveCSourceManifest(snapshot: snapshot(directory, ["A.m", "A.h", "B.h"])) }
        try directory.write("A.m", "int answer(void) { return 1; }\n")
        try directory.write("A.h", "@interface A\n@end\n")
        #expect(throws: SwiftSymbolError.self) { _ = try ObjectiveCSourceManifest(snapshot: snapshot(directory, ["A.m", "A.h"])) }
        #expect(throws: SwiftSymbolError.self) { _ = try ObjectiveCSourceManifest(snapshot: snapshot(directory, ["A.m", "A.m"])) }
        #expect(throws: SwiftSymbolError.self) { _ = try ObjectiveCSourceManifest(snapshot: snapshot(directory, Array(repeating: "A.m", count: 65))) }
    }

    private func snapshot(_ directory: TestDirectory, _ paths: [String]) throws -> ProjectSnapshot {
        try ProjectSnapshot(root: directory.url, files: paths.map { path in
            let data = try Data(contentsOf: directory.url.appendingPathComponent(path))
            return SourceFileSnapshot(relativePath: path, byteCount: data.count, sha256: FileDigest.sha256(data))
        }, skippedPaths: [])
    }
}
