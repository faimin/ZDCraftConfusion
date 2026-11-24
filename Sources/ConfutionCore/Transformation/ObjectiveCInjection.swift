import Foundation

/// Self-contained translation units only; does not load user headers/macros.
public actor ObjectiveCSyntaxValidator {
    public init() {}
    public func validate(_ candidate: RefactorCandidate) async throws -> SyntaxValidationResult {
        try Task.checkCancellation()
        let data = candidate.replacement.replacement
        let hash = FileDigest.sha256(data)
        guard data.count <= 1_048_576 else { throw CandidateError.outputLimit }
        guard candidate.replacement.relativePath.hasSuffix(".m"), let text = String(data: data, encoding: .utf8),
              !text.contains("#"), !text.contains("%:"), !text.contains("??"), !text.contains("\\"), !text.contains("\0"),
              !text.contains("asm"), !text.contains("__attribute__"), !text.contains("__"), !text.contains("_Pragma") else {
            return .init(replacementSHA256: hash, status: .unsupported, language: .objectiveC)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionOCParse-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Candidate.m")
        try data.write(to: file); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let status: SyntaxValidationStatus
        do {
            let result = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
                arguments: ["clang", "-x", "objective-c", "-fsyntax-only", file.path], directory: directory,
                environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path],
                maxOutputBytes: 65_536, timeout: .seconds(15))
            status = result.exitCode == 0 ? .passed : .failed
        } catch is CancellationError { throw CancellationError() }
        catch OwnedProcessError.timedOut { status = .timedOut }
        catch { status = .unavailable }
        return .init(replacementSHA256: hash, status: status, language: .objectiveC)
    }
}

public actor ObjectiveCInjection {
    public init() {}
    private let validator = ObjectiveCSyntaxValidator()
    public func generate(source: Data, relativePath: String, seed: UInt64, complexity: Int) async throws -> RefactorCandidate {
        try Task.checkCancellation()
        guard source.count <= 1_000_000, (1...16).contains(complexity), relativePath.hasSuffix(".m"),
              !relativePath.hasPrefix("/"), !relativePath.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { throw SwiftInjectionError.unsupportedInput }
        let prefix = "ConfutionOCInjected_"
        guard !String(decoding: source, as: UTF8.self).contains(prefix) else { throw SwiftInjectionError.alreadyInjected }
        let hash = FileDigest.sha256(source)
        let provenance = CandidateProvenance(providerID: UUID(uuidString: "9E59F05B-F089-46B2-968A-7D623EB22C09")!, modelID: "local-oc-injection", templateVersion: "append-v1:seed=\(seed):complexity=\(complexity)")
        let original = RefactorCandidate(replacement: .init(relativePath: relativePath, expectedOriginalSHA256: hash, replacement: source), provenance: provenance)
        guard try await validator.validate(original).status == .passed else { throw SwiftInjectionError.invalidSyntax }
        let identity = FileDigest.sha256(Data("\(seed):\(relativePath):\(hash)".utf8)).prefix(20)
        var suffix = "\n\n/* Confution OC file-scope injection v1 */\n"
        for index in 0..<complexity {
            suffix += "static void \(prefix)\(identity)_\(index)(void) { unsigned long value = \((seed &+ UInt64(index)) % 10000)UL; (void)(value + \(index + 1)UL); }\n"
        }
        var replacement = source; replacement.append(contentsOf: suffix.utf8)
        let candidate = RefactorCandidate(replacement: .init(relativePath: relativePath, expectedOriginalSHA256: hash, replacement: replacement), provenance: provenance)
        guard try await validator.validate(candidate).status == .passed else { throw SwiftInjectionError.invalidSyntax }
        return candidate
    }

    public func generate(snapshot: ProjectSnapshot, path: String, seed: UInt64, complexity: Int) async throws -> RefactorCandidate {
        guard let file = snapshot.files.first(where: { $0.relativePath == path }) else { throw SwiftInjectionError.unsupportedInput }
        let url = try ChangeValidator.file(root: snapshot.root, relativePath: path)
        let data = try StegoResourceLoader.readRegularFile(from: url, maxBytes: 1_000_000)
        guard FileDigest.sha256(data) == file.sha256 else { throw ChangeError.conflict(path) }
        return try await generate(source: data, relativePath: path, seed: seed, complexity: complexity)
    }
}
