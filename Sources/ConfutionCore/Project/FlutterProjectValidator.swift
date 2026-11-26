import Foundation

public enum FlutterProjectCheck: Sendable { case analyze, test }
public enum FlutterProjectCheckStatus: Sendable, Equatable { case passed, failed, unavailable, timedOut, notRequested }

public struct FlutterProjectValidationResult: Sendable {
    public let analyze: FlutterProjectCheckStatus
    public let test: FlutterProjectCheckStatus
    /// Input evidence only; these hashes are not permission to apply candidates
    /// and do not describe files a trusted tool may mutate during execution.
    public let manifestSHA256: String
    public let originalSHA256ByPath: [String: String]
    public let effectiveSHA256ByPath: [String: String]
}

/// Runs explicitly selected Flutter checks against a private, bounded copy of
/// the approved snapshot. It never runs pub get, uses the source project as cwd,
/// or writes dependencies/build products into the user's project.
actor FlutterProjectValidator {
    private let executable: URL
    public init(executable: URL) { self.executable = executable }

    func validate(_ project: FlutterProject, checks: Set<FlutterProjectCheck>, candidates: [RefactorCandidate] = [], beforeExecution: (@Sendable () throws -> Void)? = nil) async throws -> FlutterProjectValidationResult {
        try Task.checkCancellation()
        guard try project.manifestIsCurrent() else { throw ChangeError.conflict("pubspec.yaml") }
        let overlays = try validatedOverlays(candidates, project: project)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionFlutter-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        try copy(project, overlays: overlays, to: directory)
        let original = Dictionary(uniqueKeysWithValues: project.snapshot.files.map { ($0.relativePath, $0.sha256) })
        var effective = original
        for (path, bytes) in overlays { effective[path] = FileDigest.sha256(bytes) }
        func result(_ analyze: FlutterProjectCheckStatus, _ test: FlutterProjectCheckStatus) -> FlutterProjectValidationResult {
            .init(analyze: analyze, test: test, manifestSHA256: project.manifestSHA256,
                  originalSHA256ByPath: original, effectiveSHA256ByPath: effective)
        }
        guard executable.isFileURL, executable.path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: executable.path) else {
            return result(checks.contains(.analyze) ? .unavailable : .notRequested,
                          checks.contains(.test) ? .unavailable : .notRequested)
        }
        let environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path,
                           "CI": "true", "FLUTTER_SUPPRESS_ANALYTICS": "true", "DART_SUPPRESS_ANALYTICS": "true",
                           "PUB_CACHE": directory.appendingPathComponent("pub-cache").path]
        var analyze: FlutterProjectCheckStatus = .notRequested
        var test: FlutterProjectCheckStatus = .notRequested
        if checks.contains(.analyze) {
            try beforeExecution?()
            analyze = try await run(["analyze", "--no-pub"], directory: directory, environment: environment)
        }
        if checks.contains(.test) {
            let testDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionFlutterTest-\(UUID())")
            try FileManager.default.createDirectory(at: testDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: testDirectory) }
            try copy(project, overlays: overlays, to: testDirectory)
            var testEnvironment = environment
            testEnvironment["HOME"] = testDirectory.path
            testEnvironment["TMPDIR"] = testDirectory.path
            testEnvironment["PUB_CACHE"] = testDirectory.appendingPathComponent("pub-cache").path
            try beforeExecution?()
            test = try await run(["test", "--no-pub"], directory: testDirectory, environment: testEnvironment)
        }
        return result(analyze, test)
    }

    private func validatedOverlays(_ candidates: [RefactorCandidate], project: FlutterProject) throws -> [String: Data] {
        guard candidates.count <= 1000 else { throw CandidateError.outputLimit }
        var overlays: [String: Data] = [:]
        for candidate in candidates {
            let replacement = candidate.replacement
            let path = replacement.relativePath
            guard overlays[path] == nil, path.hasSuffix(".dart"),
                  let file = project.snapshot.files.first(where: { $0.relativePath == path }),
                  file.sha256 == replacement.expectedOriginalSHA256 else { throw ChangeError.conflict(path) }
            let bytes = replacement.replacement
            guard bytes.count <= 1_048_576 else { throw CandidateError.outputLimit }
            guard let text = String(data: bytes, encoding: .utf8), !text.contains("\0"),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CandidateError.invalidText }
            overlays[path] = bytes
        }
        return overlays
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

    private func copy(_ project: FlutterProject, overlays: [String: Data], to destination: URL) throws {
        let root = project.snapshot.root
        guard project.snapshot.files.count <= 1000 else { throw CandidateError.outputLimit }
        var total = 0
        var effectiveTotal = 0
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
            let effective = overlays[path] ?? data
            guard effective.count <= 16 * 1_048_576 - effectiveTotal else { throw CandidateError.outputLimit }
            effectiveTotal += effective.count
            let target = destination.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try effective.write(to: target, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        }
        let manifest = try StegoResourceLoader.readRegularFile(from: ChangeValidator.file(root: root, relativePath: "pubspec.yaml"), maxBytes: 65_536)
        guard FileDigest.sha256(manifest) == project.manifestSHA256 else { throw ChangeError.conflict("pubspec.yaml") }
        let destinationManifest = destination.appendingPathComponent("pubspec.yaml")
        try manifest.write(to: destinationManifest, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destinationManifest.path)
    }
}
