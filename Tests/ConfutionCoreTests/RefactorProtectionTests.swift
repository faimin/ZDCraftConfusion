import Foundation
import Testing
@testable import ConfutionCore

/// Replies with a scripted output selected by the exact request input.
private actor ScriptedBackend: ModelBackend {
    private(set) var requests: [GenerationRequest] = []
    let outputs: [String: String]
    init(outputs: [String: String]) { self.outputs = outputs }
    func listModels() -> [ModelDescriptor] { [] }
    nonisolated func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let output = await self.record(request)
                continuation.yield(.text(output))
                continuation.yield(.finished)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    private func record(_ request: GenerationRequest) -> String {
        requests.append(request)
        return outputs[request.input] ?? "struct Unscripted {}\n"
    }
}

struct RefactorProtectionTests {
    @Test func validationBoundsAndParsing() throws {
        let parsed = try RefactorProtection.parse(" delegateDidFinish,\n_private  Value2 ")
        #expect(parsed.symbols == ["Value2", "_private", "delegateDidFinish"])
        #expect(RefactorProtection.none.symbols.isEmpty)
        #expect(try RefactorProtection.parse("  \n ").symbols.isEmpty)
        for invalid in [["2start"], ["a-b"], ["doThing:"], ["é"], [""], ["same", "same"],
                        [String(repeating: "a", count: 129)], (0..<257).map { "n\($0)" }] {
            #expect(throws: RefactorProtectionError.self) { _ = try RefactorProtection(symbols: invalid) }
        }
        _ = try RefactorProtection(symbols: [String(repeating: "a", count: 128)])
        _ = try RefactorProtection(symbols: (0..<256).map { "n\($0)" })
    }

    @Test func tokenBoundariesAndLossDetection() throws {
        let protection = try RefactorProtection(symbols: ["foo", "bar"])
        let original = "let foo = 1 // foo\nfooBar(foo2, fooé, $foo, foo_)\n"
        #expect(protection.present(in: original) == ["foo"])
        #expect(protection.lost(original: original, candidate: "let foo = 1\nlet x = foo\n").isEmpty)
        #expect(protection.lost(original: original, candidate: "let foo = 1\n") == ["foo"])
        #expect(protection.lost(original: original, candidate: "let fooX = 1 // fooX\n") == ["foo"])
        #expect(RefactorProtection.none.lost(original: original, candidate: "").isEmpty)
    }

    @Test func templateVersionBindsSortedListAndKeepsLegacyDefault() throws {
        #expect(RefactorProtection.none.templateVersion(base: "refactor-v1") == "refactor-v1")
        let a = try RefactorProtection(symbols: ["b", "a"]), b = try RefactorProtection(symbols: ["a", "b"])
        let c = try RefactorProtection(symbols: ["a"])
        #expect(a.templateVersion(base: "refactor-v1") == b.templateVersion(base: "refactor-v1"))
        #expect(a.templateVersion(base: "refactor-v1").hasPrefix("refactor-v1+protect-"))
        #expect(a.templateVersion(base: "refactor-v1") != c.templateVersion(base: "refactor-v1"))
    }

    @Test func coordinatorSendsOnlyLocalNamesAndRefusesLostOccurrences() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let sourceA = "final class Keep { func handle() { handle2() } }\n"
        let sourceB = "final class Other { func handle() {} }\n"
        try directory.write("A.swift", sourceA)
        try directory.write("B.swift", sourceB)
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        let backend = ScriptedBackend(outputs: [
            sourceA: "final class Keep { func handle() { handle2(); handle() } }\n",
            sourceB: "final class Other { func renamed() {} }\n"
        ])
        let protection = try RefactorProtection(symbols: ["Keep", "handle", "Unrelated"])
        let result = try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["A.swift", "B.swift"], backend: backend,
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"), protection: protection)
        #expect(result.candidates.map(\.replacement.relativePath) == ["A.swift"])
        #expect(result.failures.map(\.kind) == [.protectedSymbolChanged])
        #expect(result.failures.first?.relativePath == "B.swift")
        let requests = await backend.requests
        #expect(requests.count == 2)
        #expect(requests[0].systemPrompt.hasSuffix("Protected identifiers (keep every occurrence spelled exactly): Keep, handle"))
        #expect(requests[1].systemPrompt.hasSuffix("Protected identifiers (keep every occurrence spelled exactly): handle"))
        #expect(requests.allSatisfy { !$0.systemPrompt.contains("Unrelated") })
        #expect(!requests[1].systemPrompt.contains("Keep"))
        #expect(try String(contentsOf: directory.url.appending(path: "B.swift"), encoding: .utf8) == sourceB)
    }

    @Test func emptyProtectionKeepsLegacyPrompt() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        try directory.write("A.swift", "struct A {}\n")
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        let backend = ScriptedBackend(outputs: [:])
        _ = try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["A.swift"], backend: backend,
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"))
        let request = try #require(await backend.requests.first)
        #expect(request.systemPrompt == "Refactor the supplied source without changing behavior. Return only the complete replacement source. Preserve externally visible and dynamic interfaces. Do not include explanations.")
    }

    @Test func cloudGateBindsProtectionToProvenanceAndCheckpointResume() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let source = "func keepMe() {}\n"
        try project.write("A.swift", source)
        try project.write("B.swift", "func other() {}\n")
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "fixture")
        let store = RefactorCheckpointStore(directory: storage.url)
        let gate = RefactorConsentGate(checkpointStore: store)
        let protection = try RefactorProtection(symbols: ["keepMe"])
        let backend = ScriptedBackend(outputs: [source: "func dropped() {}\n"])
        let approval = try await gate.prepare(snapshot: snapshot, paths: ["A.swift", "B.swift"], provider: provider,
            saveCheckpoint: true, protection: protection)
        #expect(approval.protection == protection)
        let result = try await gate.confirm(id: approval.id, backend: backend)
        #expect(result.failures.map(\.kind) == [.protectedSymbolChanged])
        #expect(result.candidates.map(\.provenance.templateVersion) == [protection.templateVersion(base: "refactor-v1")])
        let id = try #require(result.checkpointID)
        await #expect(throws: (any Error).self) {
            _ = try await gate.prepareResume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], provider: provider)
        }
        let resumed = try await gate.prepareResume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], provider: provider, protection: protection)
        #expect(resumed.paths == ["A.swift"])
        #expect(resumed.protection == protection)
    }

    @Test func weightedGateForwardsProtection() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        let source = "func keepMe() {}\n"
        try project.write("A.swift", source)
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "fixture")
        let gate = WeightedRefactorConsentGate()
        let protection = try RefactorProtection(symbols: ["keepMe"])
        let approval = try await gate.prepare(snapshot: snapshot, paths: ["A.swift"], providers: [.init(provider: provider, weight: 1)], protection: protection)
        #expect(approval.protection == protection)
        let backend = ScriptedBackend(outputs: [source: "func dropped() {}\n"])
        let result = try await gate.confirm(id: approval.id, backends: [provider.id: backend])
        #expect(result.failures.map(\.kind) == [.protectedSymbolChanged])
        #expect(await backend.requests.first?.systemPrompt.hasSuffix("keepMe") == true)
    }
}
