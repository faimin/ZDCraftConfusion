import Foundation

public enum LlamaRuntimeError: Error, Sendable { case incompatible }

/// Advertised capabilities only, not executable authenticity or inference.
public enum LlamaRuntimeProbe {
    public static func validate(executable: URL) async throws {
        try Task.checkCancellation()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionProbe-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try await OwnedProcessRunner.run(executable: executable, arguments: ["--help"], directory: directory,
            environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path, "HF_HUB_OFFLINE": "1"],
            maxOutputBytes: 262_144, timeout: .seconds(10))
        guard result.exitCode == 0, let help = String(data: result.output, encoding: .utf8) else { throw LlamaRuntimeError.incompatible }
        let flags = Set(help.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_")).inverted).filter { $0.hasPrefix("--") })
        let required: Set<String> = ["--offline", "--single-turn", "--no-display-prompt", "--no-conversation", "--simple-io", "--color", "--model", "--file", "--n-predict", "--ctx-size"]
        guard required.isSubset(of: flags) else { throw LlamaRuntimeError.incompatible }
    }
}
