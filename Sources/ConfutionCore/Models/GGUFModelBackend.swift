import Foundation

/// Explicitly selected llama.cpp CLI. No downloads or service fallback. The
/// caller must trust the executable; CLI flags are not an OS network sandbox.
public struct GGUFModelBackend: ModelBackend {
    private let model: URL
    private let executable: URL

    public init(model: URL, executable: URL) {
        self.model = model
        self.executable = executable
    }

    public func listModels() async throws -> [ModelDescriptor] {
        _ = try await InstalledModelInspector().inspect(model)
        return [.init(id: model.path, name: model.lastPathComponent, source: "GGUF · local file", canGenerate: false)]
    }

    public func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        let cancelled = Task.isCancelled
        return AsyncThrowingStream(bufferingPolicy: .bufferingOldest(2)) { continuation in
            let task = Task {
                do {
                    if cancelled { throw CancellationError() }
                    let text = try await generateText(request)
                    for event in [GenerationEvent.text(text), .finished] {
                        switch continuation.yield(event) {
                        case .enqueued: break
                        case .terminated: throw CancellationError()
                        case .dropped: throw ModelTransportError.slowConsumer
                        @unknown default: throw ModelTransportError.slowConsumer
                        }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    /// Await this for explicit lifecycle ownership: cancellation returns only
    /// after process reaping and prompt cleanup. Stream termination only requests
    /// cancellation and must not be treated as a joined producer.
    public func generateText(_ request: GenerationRequest) async throws -> String {
        let modelAccess = model.startAccessingSecurityScopedResource()
        let runtimeAccess = executable.startAccessingSecurityScopedResource()
        defer {
            if modelAccess { model.stopAccessingSecurityScopedResource() }
            if runtimeAccess { executable.stopAccessingSecurityScopedResource() }
        }
        try Task.checkCancellation()
        guard request.modelID == model.path, request.input.utf8.count <= 1_048_576,
              request.systemPrompt.utf8.count <= 65_536 else { throw ProviderError.invalidConfiguration }
        let inventory = try await InstalledModelInspector().inspect(model)
        guard inventory.format == .gguf else { throw ProviderError.invalidConfiguration }
        try await LlamaRuntimeProbe.validate(executable: executable)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ConfutionInference-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let prompt = directory.appendingPathComponent("prompt.txt")
        let data = Data((request.systemPrompt + "\n\n" + request.input).utf8)
        try data.write(to: prompt, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: prompt.path)
        let result = try await OwnedProcessRunner.run(executable: executable,
            arguments: ["--offline", "--model", model.path, "--file", prompt.path, "--single-turn", "--no-display-prompt", "--no-conversation", "--simple-io", "--color", "off", "--n-predict", "4096", "--ctx-size", "8192"],
            directory: directory,
            environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": directory.path, "TMPDIR": directory.path, "HF_HUB_OFFLINE": "1", "NO_PROXY": "*"],
            maxOutputBytes: 1_048_576, timeout: .seconds(600))
        try Task.checkCancellation()
        guard result.exitCode == 0, let text = String(data: result.output, encoding: .utf8), !text.isEmpty else {
            throw ProviderError.invalidResponse
        }
        // Completion is observable only after prompt files are gone.
        try FileManager.default.removeItem(at: directory)
        return text
    }
}
