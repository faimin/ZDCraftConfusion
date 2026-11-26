import Foundation

/// Closed local compilation evidence only; not application consent or a project build.
actor ObjectiveCContextValidator {
    func validate(snapshot: ProjectSnapshot, candidates: [RefactorCandidate]) async throws -> SyntaxValidationStatus {
        try Task.checkCancellation()
        let manifest = try ObjectiveCSourceManifest(snapshot: snapshot)
        let sources = try manifest.sources(overlaying: candidates)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionOCContext-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        for path in sources.keys.sorted() {
            try Task.checkCancellation()
            let file = directory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try sources[path]!.write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        let environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path]
        var status: SyntaxValidationStatus = .passed
        for path in sources.keys.sorted() where path.hasSuffix(".m") {
            try Task.checkCancellation()
            let result = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
                arguments: ["clang", "-x", "objective-c", "-fsyntax-only", "-fno-modules", "-fno-implicit-modules",
                            "-nostdinc", "-Werror", "-Wno-objc-root-class", directory.appendingPathComponent(path).path],
                directory: directory, environment: environment, maxOutputBytes: 65_536, timeout: .seconds(30))
            if result.exitCode != 0 { status = .failed; break }
        }
        try manifest.recheck()
        return status
    }
}
