import Foundation
import Testing
@testable import ConfutionCore

@Suite(.serialized) struct SwiftSyntaxValidatorTests {
    private func candidate(_ text: String, path: String = "A.swift") throws -> RefactorCandidate {
        try RefactorCandidate.extract(output: text, relativePath: path, originalSHA256: "original",
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
    }

    @Test func realCompilerDistinguishesParsingFromTypeChecking() async throws {
        let validator = SwiftSyntaxValidator()
        for source in ["struct Valid {}\n", "import NotAnInstalledModule\nlet value: Int = \"not an Int\"\n"] {
            let item = try candidate(source)
            let result = try await validator.validate(item)
            #expect(result.status == .passed)
            #expect(result.replacementSHA256 == FileDigest.sha256(item.replacement.replacement))
        }
        #expect(try await validator.validate(candidate("struct Broken { func (" )).status == .failed)
    }

    @Test func unsupportedAndUnavailableAreNotPasses() async throws {
        #expect(try await SwiftSyntaxValidator().validate(candidate("class Dart {}", path: "a.dart")).status == .unsupported)
        let missing = SwiftSyntaxValidator(executable: URL(fileURLWithPath: "/nonexistent/confution-compiler"))
        #expect(try await missing.validate(candidate("struct Valid {}" )).status == .unavailable)
        #expect(try await SwiftSyntaxValidator(executable: URL(fileURLWithPath: "/usr/bin/false")).validate(candidate("struct Valid {}" )).status == .unavailable)
    }

    @Test func rejectsOversizedAndCancelledWork() async throws {
        let item = try candidate("struct Valid {}")
        await #expect(throws: (any Error).self) { _ = try await SwiftSyntaxValidator(maxInputBytes: 4).validate(item) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await SwiftSyntaxValidator().validate(item)
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func timeoutAndActiveCancellationReapOwnedProcessAndRemoveSource() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let marker = directory.url.appendingPathComponent("started")
        let executable = try directory.write("compiler", "#!/bin/sh\nif [ \"$2\" = \"--version\" ]; then exit 0; fi\nprintf '%s\\n%s\\n' \"$$\" \"$4\" > '\(marker.path)'\nexec /bin/sleep 10\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let item = try candidate("struct Valid {}")
        let result = try await SwiftSyntaxValidator(executable: executable, timeout: .seconds(1)).validate(item)
        #expect(result.status == .timedOut)
        let first = try String(contentsOf: marker, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(first.count == 2)
        #expect(!FileManager.default.fileExists(atPath: first[1]))
        #expect(!FileManager.default.fileExists(atPath: URL(fileURLWithPath: first[1]).deletingLastPathComponent().path))
        #expect(kill(Int32(first[0])!, 0) == -1)
        try FileManager.default.removeItem(at: marker)
        let permit = SyntaxProcessPermit()
        let task = Task { try await SwiftSyntaxValidator(executable: executable, permit: permit).validate(item) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !FileManager.default.fileExists(atPath: marker.path), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(FileManager.default.fileExists(atPath: marker.path))
        let queued = Task { try await SwiftSyntaxValidator(executable: executable, permit: permit).validate(item) }
        queued.cancel()
        await #expect(throws: CancellationError.self) { _ = try await queued.value }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        let second = try String(contentsOf: marker, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(!FileManager.default.fileExists(atPath: second[1]))
        #expect(kill(Int32(second[0])!, 0) == -1)
    }
}
