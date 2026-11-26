import Foundation
import Testing
@testable import ConfutionCore

private actor IndexEchoBackend: ModelBackend {
    var inputs: [String] = []
    func listModels() async throws -> [ModelDescriptor] { [] }
    nonisolated func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                await self.record(request.input)
                continuation.yield(.text("struct Candidate {}"))
                continuation.yield(.finished)
                continuation.finish()
            }
        }
    }
    func record(_ value: String) { inputs.append(value) }
}

struct StagedCandidateGateTests {
    @Test func conversionMetadataIsBoundToReviewedConsentAndNeverExecutesDrivers() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try await git(["init", "-q"], root: directory.url)
        try directory.write("A.swift", "struct Raw {}")
        try directory.write(".gitattributes", "*.swift filter=fixture eol=lf\n")
        try await git(["add", "."], root: directory.url)
        try await git(["config", "filter.fixture.clean", "touch EXECUTED; cat"], root: directory.url)
        let gate = StagedCandidateGate()
        let approval = try await gate.prepare(root: directory.url, relativePath: "A.swift", provider: provider)
        #expect(approval.attributes.filter == "fixture")
        #expect(approval.attributes.endOfLine == "lf")
        try directory.write(".gitattributes", "*.swift filter=other eol=crlf\n")
        try await git(["add", "--", ".gitattributes"], root: directory.url)
        let backend = IndexEchoBackend()
        await #expect(throws: ProviderError.invalidConfiguration) {
            try await gate.confirm(id: approval.id, backend: backend)
        }
        #expect(await backend.inputs.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("EXECUTED").path))
        let fresh = try await gate.prepare(root: directory.url, relativePath: "A.swift", provider: provider)
        #expect(fresh.attributes.filter == "other")
        _ = try await gate.confirm(id: fresh.id, backend: backend)
        #expect(await backend.inputs == ["struct Raw {}"])
    }
    @Test func lfsPointerCannotBeApprovedAsSource() async throws {
        let pointer = Data("version https://git-lfs.github.com/spec/v1\noid sha256:\(String(repeating: "a", count: 64))\nsize 123\n".utf8)
        let gate = StagedCandidateGate(read: { _, path in
            GitIndexBlob(relativePath: path, objectID: String(repeating: "a", count: 40), data: pointer)
        })
        await #expect(throws: ProviderError.invalidConfiguration) {
            _ = try await gate.prepare(root: URL(fileURLWithPath: "/synthetic"), relativePath: "A.swift", provider: provider)
        }
    }
    @Test func historicalConsentPinsCommitAndNeverReadsCurrentIndex() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try await git(["init", "-q"], root: directory.url)
        try directory.write("A.swift", "struct Historical {}")
        try directory.write(".gitattributes", "*.swift filter=historical\n")
        try await git(["add", "."], root: directory.url)
        try await git(["-c", "user.name=Fixture", "-c", "user.email=f@example.invalid", "-c", "core.hooksPath=/dev/null", "commit", "-qm", "fixture", "--no-gpg-sign"], root: directory.url)
        let commit = try await GitCommitReader().resolve(root: directory.url, revision: "HEAD")
        try directory.write("A.swift", "struct CurrentSecret {}")
        try directory.write(".gitattributes", "*.swift filter=current\n")
        try await git(["add", "."], root: directory.url)
        let gate = StagedCandidateGate(commitID: commit)
        let consent = try await gate.prepare(root: directory.url, relativePath: "A.swift", provider: provider)
        #expect(consent.commitID == commit)
        #expect(consent.attributes.filter == "historical")
        let backend = IndexEchoBackend()
        let candidate = try await gate.confirm(id: consent.id, backend: backend)
        #expect(await backend.inputs == ["struct Historical {}"])
        #expect(candidate.commitID == commit)
        #expect(candidate.provenance.templateVersion == "refactor-v1-commit")
    }
    @Test func revocationDuringSuspendedPreflightPreventsTransmission() async throws {
        let reached = AsyncStream<Void>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        let reads = SuspendedIndexReads(reached: reached.continuation, resume: resume.stream)
        let gate = StagedCandidateGate(read: { root, path in try await reads.read(path) })
        let approval = try await gate.prepare(root: URL(fileURLWithPath: "/synthetic"), relativePath: "A.swift", provider: provider)
        let backend = IndexEchoBackend()
        let task = Task { try await gate.confirm(id: approval.id, backend: backend) }
        defer { task.cancel(); reached.continuation.finish(); resume.continuation.finish() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { for await _ in reached.stream { return }; throw CancellationError() }
            group.addTask { try await Task.sleep(for: .seconds(5)); throw URLError(.timedOut) }
            defer { group.cancelAll() }
            try await group.next()
        }
        await gate.discard(id: approval.id)
        resume.continuation.yield(())
        await #expect(throws: (any Error).self) { _ = try await task.value }
        #expect(await backend.inputs.isEmpty)
    }
    private let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "fixture")

    private func git(_ args: [String], root: URL) async throws {
        let result = try await OwnedProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/git"),
            arguments: args, directory: root, environment: ["PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"])
        #expect(result.exitCode == 0)
    }

    @Test func sendsOnlyFrozenIndexBytesAndNeverAppliesCandidate() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try await git(["init", "-q"], root: directory.url)
        let file = try directory.write("A.swift", "struct Staged {}")
        try await git(["add", "--", "A.swift"], root: directory.url)
        try directory.write("A.swift", "struct UnstagedSecret {}")
        let index = directory.url.appendingPathComponent(".git/index")
        let before = try Data(contentsOf: index)
        let gate = StagedCandidateGate()
        let approval = try await gate.prepare(root: directory.url, relativePath: "A.swift", provider: provider)
        #expect(approval.original == Data("struct Staged {}".utf8))
        let backend = IndexEchoBackend()
        let result = try await gate.confirm(id: approval.id, backend: backend)
        #expect(await backend.inputs == ["struct Staged {}"])
        #expect(result.original == Data("struct Staged {}".utf8))
        #expect(result.replacement == Data("struct Candidate {}".utf8))
        #expect(result.objectID == approval.objectID)
        #expect(try String(contentsOf: file, encoding: .utf8) == "struct UnstagedSecret {}")
        #expect(try Data(contentsOf: index) == before)
        await #expect(throws: (any Error).self) { _ = try await gate.confirm(id: approval.id, backend: backend) }
    }

    @Test func changedIndexAndDiscardPreventTransmission() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try await git(["init", "-q"], root: directory.url)
        try directory.write("A.swift", "struct First {}")
        try await git(["add", "--", "A.swift"], root: directory.url)
        let gate = StagedCandidateGate()
        let approval = try await gate.prepare(root: directory.url, relativePath: "A.swift", provider: provider)
        try directory.write("A.swift", "struct Second {}")
        try await git(["add", "--", "A.swift"], root: directory.url)
        let backend = IndexEchoBackend()
        await #expect(throws: (any Error).self) { _ = try await gate.confirm(id: approval.id, backend: backend) }
        let second = try await gate.prepare(root: directory.url, relativePath: "A.swift", provider: provider)
        await gate.discard(id: second.id)
        await #expect(throws: (any Error).self) { _ = try await gate.confirm(id: second.id, backend: backend) }
        #expect(await backend.inputs.isEmpty)
    }

    @Test func binaryIndexCannotBeApproved() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try await git(["init", "-q"], root: directory.url)
        try directory.write("A.swift", "binary\0payload")
        try await git(["add", "--", "A.swift"], root: directory.url)
        await #expect(throws: (any Error).self) {
            _ = try await StagedCandidateGate().prepare(root: directory.url, relativePath: "A.swift", provider: provider)
        }
    }
}

private actor SuspendedIndexReads {
    var count = 0
    let reached: AsyncStream<Void>.Continuation
    let resume: AsyncStream<Void>
    init(reached: AsyncStream<Void>.Continuation, resume: AsyncStream<Void>) { self.reached = reached; self.resume = resume }
    func read(_ path: String) async throws -> GitIndexBlob {
        count += 1
        if count > 1 {
            reached.yield(())
            for await _ in resume { break }
        }
        return GitIndexBlob(relativePath: path, objectID: String(repeating: "a", count: 40), data: Data("struct A {}".utf8))
    }
}
