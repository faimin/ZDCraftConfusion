import Foundation
import Darwin
import Testing
@testable import ConfutionCore

private actor SyntheticBackend: ModelBackend {
    var calls = 0
    let truncated: Bool
    init(truncated: Bool = false) { self.truncated = truncated }
    func listModels() -> [ModelDescriptor] { [] }
    nonisolated func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self.record()
                continuation.yield(.text("struct Changed {}\n"))
                if !self.truncated { continuation.yield(.finished) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    private func record() { calls += 1 }
}

struct RefactorCoordinatorTests {
    @Test func replacedFIFOIsRejectedBeforeBackendInvocation() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let file = try directory.write("A.swift", "original")
        let snapshot = try await ProjectScanner().scan(root: directory.url)
        try FileManager.default.removeItem(at: file)
        #expect(mkfifo(file.path, 0o600) == 0)
        let backend = SyntheticBackend()
        let result = try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["A.swift"], backend: backend,
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        #expect(result.candidates.isEmpty)
        #expect(result.failures.map(\.kind) == [.sourceUnreadable])
        #expect(await backend.calls == 0)
    }
    @Test func projectContextIsCheckedBeforeEveryFileAndMutationStopsLaterSends() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        for name in ["A.swift", "B.swift"] { try directory.write(name, "original") }
        let marker = try directory.write("pubspec.yaml", "original")
        let snapshot = try await ProjectScanner().scan(root: directory.url)
        let backend = SyntheticBackend()
        await #expect(throws: FlutterProjectError.self) {
            try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["A.swift", "B.swift"], backend: backend,
                provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"),
                beforeRequest: {
                    guard try String(contentsOf: marker, encoding: .utf8) == "original" else { throw FlutterProjectError.invalidManifest }
                }, onCandidate: { _ in try Data("changed".utf8).write(to: marker) })
        }
        #expect(await backend.calls == 1)
    }
    @Test func failureClassificationCoversLocalProtocolAndConfigurationErrors() {
        let cases: [(any Error, RefactorFailureKind)] = [
            (ProviderError.missingCredential, .authentication), (ProviderError.invalidConfiguration, .configuration),
            (ModelTransportError.httpStatus(503), .server), (ModelTransportError.truncatedStream, .truncatedOutput),
            (CandidateError.outputLimit, .outputLimit), (CandidateError.ambiguousFencing, .invalidOutput),
            (SSEError.invalidUTF8, .invalidOutput), (OwnedProcessError.timedOut, .timedOut),
            (LlamaRuntimeError.incompatible, .runtime), (URLError(.networkConnectionLost), .transport)
        ]
        for (error, expected) in cases { #expect(RefactorFailureKind.classify(error) == expected) }
    }
    @Test func typedFailuresRedactErrorsAndStopAfterAuthenticationFailure() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        for name in ["A.swift", "B.swift"] { try directory.write(name, "original") }
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        let backend = FailingQueueBackend(error: ModelTransportError.httpStatus(401))
        let result = try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["A.swift", "B.swift"], backend: backend,
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        #expect(result.failures.map(\.kind) == [.authentication, .notAttempted])
        #expect(await backend.calls == 1)
        let secret = FailingQueueBackend(error: NSError(domain: "SECRET_PROMPT_TOKEN", code: 3, userInfo: [NSLocalizedDescriptionKey: "SECRET_RESPONSE_BODY"]))
        let unknown = try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["A.swift"], backend: secret,
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        #expect(unknown.failures.first?.kind == .unknown)
        #expect(unknown.failures.allSatisfy { !$0.reason.contains("SECRET") })
    }

    @Test func transientFailureKeepsPerFileQueueAndClassifiesTimeout() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        for name in ["A.swift", "B.swift"] { try directory.write(name, "original") }
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        for (error, expected) in [(ModelTransportError.httpStatus(429) as any Error, RefactorFailureKind.rateLimited), (URLError(.timedOut), .timedOut)] {
            let backend = FailingQueueBackend(error: error)
            let result = try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["A.swift", "B.swift"], backend: backend,
                provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
            #expect(result.failures.map(\.kind) == [expected, expected])
            #expect(await backend.calls == 2)
        }
    }
    @Test func checkpointIsDurableBeforeQueueContinuesAndStorageFailureStopsSending() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("project/A.swift", "original A")
        try directory.write("project/B.swift", "original B")
        let snapshot = try await ProjectScanner().scan(root: directory.url.appendingPathComponent("project"), options: .init())
        let provenance = CandidateProvenance(providerID: UUID(), modelID: "fixture", templateVersion: "v1")
        let paths = ["A.swift", "B.swift"]
        let store = RefactorCheckpointStore(directory: directory.url.appendingPathComponent("state"))
        let id = try await store.create(snapshot: snapshot, paths: paths, provenance: provenance)
        let backend = SyntheticBackend()
        await #expect(throws: CocoaError.self) {
            _ = try await RefactorCoordinator().generate(snapshot: snapshot, paths: paths, backend: backend, provenance: provenance,
                onCandidate: { candidate in
                    try await store.record(candidate, id: id)
                    throw CocoaError(.fileWriteOutOfSpace)
                })
        }
        #expect(await backend.calls == 1)
        let state = try await store.resume(id: id, snapshot: snapshot, paths: paths, provenance: provenance)
        #expect(state.remainingPaths == ["B.swift"])
        #expect(state.candidates.map(\.replacement.relativePath) == ["A.swift"])
    }
    @Test func aggregateBudgetStopsQueueBeforeRetainingExcessOutput() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        for name in ["A.swift", "B.swift", "C.swift"] { try directory.write(name, "original") }
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        let backend = SyntheticBackend()
        let result = try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["A.swift", "B.swift", "C.swift"], backend: backend,
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"), maxOutputBytes: 32, maxTotalCandidateBytes: 32)
        #expect(result.candidates.count == 1)
        #expect(result.failures.map(\.relativePath) == ["B.swift", "C.swift"])
        #expect(result.failures.map(\.kind) == [.aggregateLimit, .aggregateLimit])
        #expect(await backend.calls == 2)
    }
    @Test func truncatedAndOversizedOutputsNeverBecomeCandidates() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("A.swift", "original")
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        for (backend, limit) in [(SyntheticBackend(truncated: true), 1024), (SyntheticBackend(), 4)] {
            let result = try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["A.swift"], backend: backend,
                provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"), maxOutputBytes: limit)
            #expect(result.candidates.isEmpty)
            #expect(result.failures.count == 1)
        }
    }

    @Test func cancelledQueueDoesNotSendSource() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("A.swift", "original")
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        let backend = SyntheticBackend()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["A.swift"], backend: backend,
                provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(await backend.calls == 0)
    }
    @Test func generatesCandidatesWithoutWritingFiles() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let file = try directory.write("A.swift", "struct Original {}\n")
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        let backend = SyntheticBackend()
        let result = try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["A.swift"], backend: backend,
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "refactor-v1"))
        #expect(result.candidates.count == 1)
        #expect(result.failures.isEmpty)
        #expect(try String(contentsOf: file, encoding: .utf8) == "struct Original {}\n")
        #expect(await backend.calls == 1)
    }

    @Test func staleSnapshotBlocksSourceTransmission() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("A.swift", "original")
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        try directory.write("A.swift", "external edit")
        let backend = SyntheticBackend()
        let result = try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["A.swift"], backend: backend,
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        #expect(result.candidates.isEmpty)
        #expect(result.failures.map(\.relativePath) == ["A.swift"])
        #expect(result.failures.first?.kind == .sourceChanged)
        #expect(await backend.calls == 0)
    }
}

private actor FailingQueueBackend: ModelBackend {
    let error: any Error
    var calls = 0
    init(error: any Error) { self.error = error }
    func listModels() async throws -> [ModelDescriptor] { [] }
    nonisolated func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self.record()
                continuation.finish(throwing: self.error)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    private func record() { calls += 1 }
}
