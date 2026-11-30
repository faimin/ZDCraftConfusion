import Foundation
import Testing
@testable import ConfutionCore

@Suite(.serialized) struct SwiftSystemImportTests {
    @Test func allowlistedSystemImportsAreKeptAndCandidatesTypecheck() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.swift", "import Foundation\nimport Dispatch\n\nfinal class Store { func digest(_ data: Data) -> Int { data.count } }\n")
        try project.write("B.swift", "import Foundation\nfunc run() -> Int { Store().digest(Data()) }\n")
        let snapshot = try await ProjectScanner().scan(root: project.url)
        let tool = SwiftSymbolTool()
        let methods = try await tool.generate(snapshot: snapshot, kind: .methods, prefix: "cf_")
        #expect(Set(methods.mapping.entries.map(\.original)) == ["digest", "run"])
        let texts = methods.candidates.map { String(decoding: $0.replacement.replacement, as: UTF8.self) }
        #expect(texts.allSatisfy { $0.hasPrefix("import Foundation\n") && !$0.contains("digest") })
        let classes = try await tool.generate(snapshot: snapshot, kind: .classes, prefix: "CF_")
        #expect(classes.mapping.entries.map(\.original) == ["Store"])
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(.init(projectRoot: project.url, replacements: classes.candidates.map(\.replacement)))
        try await store.restore(transactionID: id)
        for file in snapshot.files {
            #expect(FileDigest.sha256(try Data(contentsOf: project.url.appendingPathComponent(file.relativePath))) == file.sha256)
        }
    }

    @Test func otherImportFormsStayRefused() async throws {
        for source in ["import UIKit\nfinal class A {}\n", "import AppKit\nfinal class A {}\n", "import struct Foundation.Data\nfinal class A {}\n",
                       "import Foundation.NSString\nfinal class A {}\n", "final class A {}\nfunc f() { }\nimport Foundation\n",
                       "    import Foundation\nfinal class A {}\n", "import Foundation; final class A {}\n", "import MyLocalModule\nfinal class A {}\n"] {
            let project = try TestDirectory()
            defer { project.remove() }
            try project.write("A.swift", source)
            let snapshot = try await ProjectScanner().scan(root: project.url)
            await #expect(throws: SwiftSymbolError.unsupported) {
                try await SwiftSymbolTool().generate(snapshot: snapshot, kind: .classes, prefix: "CF_")
            }
        }
    }

    @Test func plainStringsAreAllowedButNamesInsideStringsBlockRenaming() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        try project.write("A.swift", "final class Store { func label() -> String { \"Store \\n caf\u{00E9} \\u{1F600} \\\"q\\\"\" } }\nfunc show() -> String { Store().label() }\n")
        let snapshot = try await ProjectScanner().scan(root: project.url)
        let methods = try await SwiftSymbolTool().generate(snapshot: snapshot, kind: .methods, prefix: "cf_")
        #expect(Set(methods.mapping.entries.map(\.original)) == ["label", "show"])
        let text = String(decoding: try #require(methods.candidates.first).replacement.replacement, as: UTF8.self)
        #expect(text.contains("\"Store \\n caf\u{00E9}"))
        await #expect(throws: SwiftSymbolError.ambiguousReference) {
            try await SwiftSymbolTool().generate(snapshot: snapshot, kind: .classes, prefix: "CF_")
        }
        for source in ["final class A { func f(_ x: Int) -> String { \"\\(x)\" } }\n",
                       "final class A { let s = \"\"\"\n  text\n  \"\"\" }\n",
                       "final class A { let s = \"open\n\" }\n",
                       "final class A { let s = \"\\q\" }\n"] {
            try project.write("A.swift", source)
            let changed = try await ProjectScanner().scan(root: project.url)
            await #expect(throws: SwiftSymbolError.unsupported) {
                try await SwiftSymbolTool().generate(snapshot: changed, kind: .classes, prefix: "CF_")
            }
        }
    }

    @Test func escapedNamesAndRuntimeLookupAPIsBlockRenaming() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        try project.write("A.swift", "final class Foo {}\nfunc label() -> String { \"F\\u{6F}o\" }\n")
        await #expect(throws: SwiftSymbolError.ambiguousReference) {
            try await SwiftSymbolTool().generate(snapshot: try await ProjectScanner().scan(root: project.url), kind: .classes, prefix: "CF_")
        }
        for source in ["import Foundation\nfinal class Foo {}\nfunc find() -> AnyClass? { NSClassFromString(\"Fo\" + \"o\") }\n",
                       "import Foundation\nfinal class Foo {}\nfunc find() -> AnyClass? { Bundle.main.classNamed(\"x\") }\n",
                       "import Foundation\nfinal class Foo { func run() {} }\nfunc name() -> String { NSStringFromSelector(Selector((\"run\"))) }\n"] {
            try project.write("A.swift", source)
            await #expect(throws: SwiftSymbolError.unsupported) {
                try await SwiftSymbolTool().generate(snapshot: try await ProjectScanner().scan(root: project.url), kind: .classes, prefix: "CF_")
            }
        }
    }
}
