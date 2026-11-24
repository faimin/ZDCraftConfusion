import Foundation
import Testing
@testable import ConfutionCore

@Suite(.serialized) struct SwiftScopeValidatorTests {
    private func candidate(_ snapshot: ProjectSnapshot, output: String, path: String = "A.swift") throws -> RefactorCandidate {
        try .extract(output: output, relativePath: path,
            originalSHA256: #require(snapshot.files.first { $0.relativePath == path }).sha256,
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
    }

    @Test func actualCompilerChecksUnchangedCrossFileReferencesWithoutMergingPrivateScopes() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("A.swift", "struct Shared { let value: Int }\nprivate let local = 1\n")
        try directory.write("B.swift", "func answer() -> Int { Shared(value: 42).value }\nprivate let local = 2\n")
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        let good = try candidate(snapshot, output: "struct Shared { let value: Int }\nprivate let local = 3\n")
        let validator = SwiftScopeValidator()
        let passed = try await validator.validate(snapshot: snapshot, candidates: [good])
        #expect(passed.status == .passed)
        #expect(passed.files.map(\.relativePath) == ["A.swift", "B.swift"])
        #expect(passed.files[0].effectiveSHA256 == FileDigest.sha256(good.replacement.replacement))
        #expect(passed.files[1].effectiveSHA256 == snapshot.files.first { $0.relativePath == "B.swift" }?.sha256)
        let broken = try candidate(snapshot, output: "struct Renamed { let value: Int }\n")
        #expect(try await validator.validate(snapshot: snapshot, candidates: [broken]).status == .failed)
        #expect(try String(contentsOf: directory.url.appendingPathComponent("A.swift"), encoding: .utf8).contains("struct Shared"))
    }

    @Test func staleScopeDuplicatesUnsupportedAndBoundsNeverBecomePasses() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let file = try directory.write("A.swift", "struct A {}\n")
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        let good = try candidate(snapshot, output: "struct B {}\n")
        let unavailable = SwiftScopeValidator(executable: URL(fileURLWithPath: "/missing/compiler"))
        #expect(try await unavailable.validate(snapshot: snapshot, candidates: [good]).status == .unavailable)
        let unsupported = try candidate(snapshot, output: "import Foundation\nstruct B {}\n")
        #expect(try await unavailable.validate(snapshot: snapshot, candidates: [unsupported]).status == .unsupported)
        await #expect(throws: (any Error).self) { try await unavailable.validate(snapshot: snapshot, candidates: [good, good]) }
        let duplicate = ProjectSnapshot(root: snapshot.root, files: snapshot.files + snapshot.files, skippedPaths: [])
        await #expect(throws: (any Error).self) { try await unavailable.validate(snapshot: duplicate, candidates: [good]) }
        await #expect(throws: (any Error).self) { try await SwiftScopeValidator(maxTotalBytes: 2).validate(snapshot: snapshot, candidates: [good]) }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await unavailable.validate(snapshot: snapshot, candidates: [good])
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        try Data("external edit".utf8).write(to: file)
        await #expect(throws: (any Error).self) { try await unavailable.validate(snapshot: snapshot, candidates: [good]) }
    }

    @Test func mutationDuringCompilerRunIsRejectedAndTimeoutRemovesPrivateFiles() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let source = try directory.write("A.swift", "struct A {}\n")
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        let item = try candidate(snapshot, output: "struct B {}\n")
        let marker = directory.url.appendingPathComponent("marker")
        let executable = try directory.write("compiler", """
        #!/bin/sh
        if [ "$2" = "--version" ]; then exit 0; fi
        if [ "$1" = "--sdk" ]; then printf '%s\\n' '\(directory.url.path)'; exit 0; fi
        printf '%s\\n' "$PWD" > '\(marker.path)'
        printf 'external' > '\(source.path)'
        exit 0
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        await #expect(throws: ChangeError.self) {
            try await SwiftScopeValidator(executable: executable).validate(snapshot: snapshot, candidates: [item])
        }
        let privatePath = try String(contentsOf: marker, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(!FileManager.default.fileExists(atPath: privatePath))
        try Data("struct A {}\n".utf8).write(to: source)
        try Data("""
        #!/bin/sh
        if [ "$2" = "--version" ]; then exit 0; fi
        if [ "$1" = "--sdk" ]; then printf '%s\\n' '\(directory.url.path)'; exit 0; fi
        printf '%s\\n%s\\n' "$$" "$PWD" > '\(marker.path)'
        exec /bin/sleep 10
        """.utf8).write(to: executable)
        let result = try await SwiftScopeValidator(executable: executable, timeout: .seconds(1)).validate(snapshot: snapshot, candidates: [item])
        #expect(result.status == .timedOut)
        let lines = try String(contentsOf: marker, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(kill(try #require(Int32(lines[0])), 0) == -1)
        #expect(!FileManager.default.fileExists(atPath: lines[1]))
    }
}
