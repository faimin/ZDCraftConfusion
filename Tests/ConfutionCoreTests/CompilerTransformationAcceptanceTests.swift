import Foundation
import Testing
@testable import ConfutionCore

@Suite(.serialized) struct CompilerTransformationAcceptanceTests {
    private func run(_ arguments: [String], directory: URL) async throws -> OwnedProcessResult {
        try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"), arguments: arguments,
            directory: directory, maxOutputBytes: 65_536, timeout: .seconds(90))
    }

    @Test func swiftSymbolChangePreservesSyntheticOutputAndExactRestore() async throws {
        let project = try TestDirectory(), storage = try TestDirectory(), harness = try TestDirectory()
        defer { project.remove(); storage.remove(); harness.remove() }
        try project.write("A.swift", "final class Engine { func answer(value: Int) -> Int { value } }\n")
        try project.write("B.swift", "func use() -> Int { Engine().answer(value: 42) }\n")
        let snapshot = try await ProjectScanner().scan(root: project.url)
        let entry = try harness.write("main.swift", "print(use())\n")
        let binary = harness.url.appendingPathComponent("program")
        let sourcePaths = snapshot.files.map { project.url.appendingPathComponent($0.relativePath).path }
        func output() async throws -> Data {
            let built = try await run(["swiftc"] + sourcePaths + [entry.path, "-o", binary.path], directory: harness.url)
            #expect(built.exitCode == 0)
            let executed = try await OwnedProcessRunner.run(executable: binary, arguments: [], directory: harness.url)
            #expect(executed.exitCode == 0)
            return executed.output
        }
        let original = try await output()
        #expect(original == Data("42\n".utf8))
        // Class-only mapping leaves external harness entry point `use` unchanged.
        let result = try await SwiftSymbolTool().generate(snapshot: snapshot, kind: .classes, prefix: "CF_")
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(.init(projectRoot: project.url, replacements: result.candidates.map(\.replacement)))
        #expect(try await output() == original)
        try await store.restore(transactionID: id)
        for file in snapshot.files { #expect(FileDigest.sha256(try Data(contentsOf: project.url.appendingPathComponent(file.relativePath))) == file.sha256) }
    }

    @Test func objectiveCSelectorAndInjectionPreserveSyntheticRuntimeOutput() async throws {
        let project = try TestDirectory(), storage = try TestDirectory(), harness = try TestDirectory()
        defer { project.remove(); storage.remove(); harness.remove() }
        try project.write("Engine.m", """
        __attribute__((objc_root_class)) @interface Engine
        - (int)answer:(int)value plus:(int)other;
        @end
        @implementation Engine
        - (int)answer:(int)value plus:(int)other { return value + other; }
        @end
        int use(Engine *e) { return [e answer:40 plus:2]; }
        """)
        let snapshot = try await ProjectScanner().scan(root: project.url)
        let main = try harness.write("main.m", """
        #include <stdio.h>
        #include <objc/runtime.h>
        extern int use(id);
        int main(void) {
            id object = class_createInstance(objc_getClass("Engine"), 0);
            if (!object) return 2;
            printf("%d\\n", use(object));
            object_dispose(object);
            return 0;
        }
        """)
        let binary = harness.url.appendingPathComponent("program")
        let source = project.url.appendingPathComponent("Engine.m")
        func output() async throws -> Data {
            let built = try await run(["clang", source.path, main.path, "-lobjc", "-o", binary.path], directory: harness.url)
            #expect(built.exitCode == 0)
            let executed = try await OwnedProcessRunner.run(executable: binary, arguments: [], directory: harness.url)
            #expect(executed.exitCode == 0)
            return executed.output
        }
        let original = try await output()
        #expect(original == Data("42\n".utf8))
        let result = try await ObjectiveCSymbolTool().generate(snapshot: snapshot, prefix: "cf_")
        let store = ChangeStore(storageDirectory: storage.url)
        let id = try await store.apply(.init(projectRoot: project.url, replacements: result.candidates.map(\.replacement)))
        #expect(try await output() == original)
        try await store.restore(transactionID: id)
        #expect(FileDigest.sha256(try Data(contentsOf: source)) == snapshot.files[0].sha256)
        // Separate pure-C-compatible .m injection fixture; no project headers/attributes.
        let simple = try project.write("Plain.m", "int answer(void) { return 42; }\n")
        let injected = try await ObjectiveCInjection().generate(source: Data(contentsOf: simple), relativePath: "Plain.m", seed: 7, complexity: 4)
        let plainMain = try harness.write("plain.c", "#include <stdio.h>\nextern int answer(void);\nint main(void) { printf(\"%d\\n\", answer()); return 0; }\n")
        let injectionID = try await store.apply(.init(projectRoot: project.url, replacements: [injected.replacement]))
        #expect(try await run(["clang", simple.path, plainMain.path, "-o", binary.path], directory: harness.url).exitCode == 0)
        #expect(try await OwnedProcessRunner.run(executable: binary, arguments: [], directory: harness.url).output == original)
        try await store.restore(transactionID: injectionID)
        #expect(try Data(contentsOf: simple) == Data("int answer(void) { return 42; }\n".utf8))
    }
}
