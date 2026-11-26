import Foundation
import Testing
@testable import ConfutionCore

struct ObjectiveCASTLocationsTests {
    @Test func installedClangAttributesActualHeaderImplementationAndMessageBytes() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let header = try directory.write("A.h", "@interface Engine\n- (int)answer;\n@end\n")
        let input = try directory.write("A.m", "#import \"A.h\"\n@implementation Engine\n- (int)answer { return 42; }\n@end\nint use(Engine *e) { return [e answer]; }\n")
        let output = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["clang", "-x", "objective-c", "-fsyntax-only", "-fno-modules", "-nostdinc", "-Xclang", "-ast-dump=json", input.path],
            directory: directory.url, environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.url.path, "TMPDIR": directory.url.path],
            maxOutputBytes: 1_048_576, timeout: .seconds(30))
        #expect(output.exitCode == 0)
        let tree = try #require(JSONSerialization.jsonObject(with: output.output) as? [String: Any])
        let nodes = try ObjectiveCASTLocations.collect(tree: tree, inputPath: input.path, allowedFiles: [header.path, input.path])
        #expect(nodes.map(\.file) == [header.path, input.path, input.path])
        #expect(nodes.map { $0.node["kind"] as? String } == ["ObjCMethodDecl", "ObjCMethodDecl", "ObjCMessageExpr"])
        for node in nodes {
            let bytes = try Data(contentsOf: URL(fileURLWithPath: node.file))
            #expect(node.start >= 0 && node.end < bytes.count)
            #expect(String(decoding: bytes[node.start...node.end], as: UTF8.self).contains("answer"))
        }
    }

    @Test func orderedLocationElisionDoesNotConfuseIncluderWithOwner() throws {
        let tree: [String: Any] = ["kind": "TranslationUnitDecl", "inner": [
            ["kind": "ObjCInterfaceDecl", "loc": ["file": "/private/A.h", "offset": 11], "inner": [
                ["kind": "ObjCMethodDecl", "name": "answer", "loc": ["offset": 18, "includedFrom": ["file": "/private/A.m"]],
                 "range": ["begin": ["offset": 18], "end": ["offset": 30]]]
            ]],
            ["kind": "ObjCImplementationDecl", "loc": ["file": "/private/A.m", "offset": 30], "inner": [
                ["kind": "ObjCMethodDecl", "name": "answer", "range": ["begin": ["offset": 37], "end": ["offset": 80]]]
            ]],
            ["kind": "FunctionDecl", "range": ["begin": ["offset": 90], "end": ["offset": 140]], "inner": [
                ["kind": "ObjCMessageExpr", "selector": "answer", "range": ["begin": ["offset": 119], "end": ["offset": 138]]]
            ]]
        ]]
        let nodes = try ObjectiveCASTLocations.collect(tree: tree, inputPath: "/private/A.m", allowedFiles: ["/private/A.m", "/private/A.h"])
        #expect(nodes.map(\.file) == ["/private/A.h", "/private/A.m", "/private/A.m"])
        #expect(nodes.map(\.start) == [18, 37, 119])
    }

    @Test func unknownMacroAndCrossFileLocationsCannotAuthorizeOffsets() throws {
        let ranges: [[String: Any]] = [
            ["begin": ["offset": 1, "file": "/outside.h"], "end": ["offset": 2]],
            ["begin": ["spellingLoc": ["offset": 1], "expansionLoc": ["offset": 2]], "end": ["offset": 3]],
            ["begin": ["offset": 1, "file": "/A.h"], "end": ["offset": 2, "file": "/A.m"]],
            ["begin": ["offset": -1], "end": ["offset": 2]]
        ]
        for range in ranges {
            let tree: [String: Any] = ["kind": "ObjCMethodDecl", "range": range]
            #expect(throws: SwiftSymbolError.self) {
                _ = try ObjectiveCASTLocations.collect(tree: tree, inputPath: "/A.m", allowedFiles: ["/A.m", "/A.h"])
            }
        }
    }
}
