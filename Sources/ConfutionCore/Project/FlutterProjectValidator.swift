import Foundation

public enum FlutterProjectCheck: Sendable { case analyze, test }
public enum FlutterProjectCheckStatus: Sendable, Equatable { case passed, failed, unavailable, timedOut }

public struct FlutterProjectValidationResult: Sendable {
    public let analyze: FlutterProjectCheckStatus
    public let test: FlutterProjectCheckStatus
}

/// Runs explicitly selected Flutter checks against a private, bounded copy of
/// the approved snapshot. It never runs pub get, uses the source project as cwd,
/// or writes dependencies/build products into the user's project.
public actor FlutterProjectValidator {
    private let executable: URL
    public init(executable: URL) { self.executable = executable }

    public func validate(_ project: FlutterProject, checks: Set<FlutterProjectCheck>) async throws -> FlutterProjectValidationResult {
        try Task.checkCancellation()
        guard try project.manifestIsCurrent() else { throw ChangeError.conflict("pubspec.yaml") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionFlutter-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        try copy(project, to: directory)
        guard executable.isFileURL, executable.path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: executable.path) else {
            return .init(analyze: .unavailable, test: .unavailable)
        }
        let environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path,
                           "CI": "true", "FLUTTER_SUPPRESS_ANALYTICS": "true", "DART_SUPPRESS_ANALYTICS": "true",
                           "PUB_CACHE": directory.appendingPathComponent("pub-cache").path]
        var analyze: FlutterProjectCheckStatus = .unavailable
        var test: FlutterProjectCheckStatus = .unavailable
        if checks.contains(.analyze) { analyze = try await run(["analyze", "--no-pub"], directory: directory, environment: environment) }
        if checks.contains(.test) {
            let testDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionFlutterTest-\(UUID())")
            try FileManager.default.createDirectory(at: testDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: testDirectory) }
            try copy(project, to: testDirectory)
            var testEnvironment = environment
            testEnvironment["HOME"] = testDirectory.path
            testEnvironment["TMPDIR"] = testDirectory.path
            testEnvironment["PUB_CACHE"] = testDirectory.appendingPathComponent("pub-cache").path
            test = try await run(["test", "--no-pub"], directory: testDirectory, environment: testEnvironment)
        }
        return .init(analyze: analyze, test: test)
    }

    private func run(_ arguments: [String], directory: URL, environment: [String: String]) async throws -> FlutterProjectCheckStatus {
        do {
            let result = try await OwnedProcessRunner.run(executable: executable, arguments: arguments, directory: directory,
                environment: environment, maxOutputBytes: 65_536, timeout: .seconds(60))
            return result.exitCode == 0 ? .passed : .failed
        } catch OwnedProcessError.timedOut { return .timedOut }
        catch is CancellationError { throw CancellationError() }
        catch { return .unavailable }
    }

    private func copy(_ project: FlutterProject, to destination: URL) throws {
        let root = project.snapshot.root
        guard project.snapshot.files.count <= 1000 else { throw CandidateError.outputLimit }
        var total = 0
        var destinations: Set<String> = []
        for file in project.snapshot.files {
            guard destinations.insert(file.relativePath.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
                throw ChangeError.conflict(file.relativePath)
            }
        }
        for file in project.snapshot.files {
            try Task.checkCancellation()
            let path = file.relativePath
            let source = try ChangeValidator.file(root: root, relativePath: path)
            let data = try StegoResourceLoader.readRegularFile(from: source, maxBytes: 1_048_576)
            guard FileDigest.sha256(data) == file.sha256 else {
                throw ChangeError.conflict(path)
            }
            guard data.count <= 16 * 1_048_576 - total else { throw CandidateError.outputLimit }
            total += data.count
            let target = destination.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: target, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        }
        let manifest = try StegoResourceLoader.readRegularFile(from: ChangeValidator.file(root: root, relativePath: "pubspec.yaml"), maxBytes: 65_536)
        guard FileDigest.sha256(manifest) == project.manifestSHA256 else { throw ChangeError.conflict("pubspec.yaml") }
        let destinationManifest = destination.appendingPathComponent("pubspec.yaml")
        try manifest.write(to: destinationManifest, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destinationManifest.path)
    }
}
