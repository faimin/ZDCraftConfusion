import Foundation
import Testing
@testable import ConfutionCore

private actor PromptRecordingBackend: ModelBackend {
    private(set) var prompts: [String] = []
    let output: String
    init(output: String) { self.output = output }
    func listModels() -> [ModelDescriptor] { [] }
    nonisolated func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let output = await self.record(request.systemPrompt)
                continuation.yield(.text(output))
                continuation.yield(.finished)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    private func record(_ prompt: String) -> String { prompts.append(prompt); return output }
}

struct StagedProtectionTests {
    private let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "fixture")
    private let source = "@objc func keepMe() {}\nfunc caller() { keepMe() }\n"

    private func gate() -> StagedCandidateGate {
        let source = source
        return StagedCandidateGate(read: { _, path in
            GitIndexBlob(relativePath: path, objectID: String(repeating: "b", count: 40), data: Data(source.utf8))
        })
    }

    @Test func protectedNamesAreBoundToStagedConsentAndRefuseLosingCandidates() async throws {
        let protection = try RefactorProtection(symbols: ["keepMe", "absent"])
        let gate = gate()
        let consent = try await gate.prepare(root: URL(fileURLWithPath: "/synthetic"), relativePath: "A.swift",
            provider: provider, protection: protection)
        #expect(consent.protection == protection)
        let losing = PromptRecordingBackend(output: "@objc func renamed() {}\nfunc caller() { renamed() }\n")
        await #expect(throws: RefactorFailureKind.protectedSymbolChanged) {
            _ = try await gate.confirm(id: consent.id, backend: losing)
        }
        let prompts = await losing.prompts
        #expect(prompts.count == 1)
        #expect(prompts.first?.hasSuffix("Protected identifiers (keep every occurrence spelled exactly): keepMe") == true)
        #expect(prompts.first?.contains("absent") == false)

        let fresh = try await gate.prepare(root: URL(fileURLWithPath: "/synthetic"), relativePath: "A.swift",
            provider: provider, protection: protection)
        let keeping = PromptRecordingBackend(output: "@objc func keepMe() { }\nfunc caller2() { keepMe() }\n")
        let candidate = try await gate.confirm(id: fresh.id, backend: keeping)
        #expect(candidate.provenance.templateVersion == protection.templateVersion(base: "refactor-v1-index"))
    }

    @Test func dynamicSurfaceDetectionAppliesToStagedSourceAndDefaultKeepsLegacyPrompt() async throws {
        let gate = gate()
        let detecting = try RefactorProtection(symbols: [], detectsDynamicSurfaces: true)
        let consent = try await gate.prepare(root: URL(fileURLWithPath: "/synthetic"), relativePath: "A.swift",
            provider: provider, protection: detecting)
        let losing = PromptRecordingBackend(output: "@objc func renamed() {}\nfunc caller() { renamed() }\n")
        await #expect(throws: RefactorFailureKind.protectedSymbolChanged) {
            _ = try await gate.confirm(id: consent.id, backend: losing)
        }
        #expect(await losing.prompts.first?.hasSuffix(": keepMe") == true)

        let plain = try await gate.prepare(root: URL(fileURLWithPath: "/synthetic"), relativePath: "A.swift", provider: provider)
        #expect(plain.protection == .none)
        let legacy = PromptRecordingBackend(output: "func anything() {}\n")
        let candidate = try await gate.confirm(id: plain.id, backend: legacy)
        #expect(await legacy.prompts == [RefactorCoordinator.systemPrompt])
        #expect(candidate.provenance.templateVersion == "refactor-v1-index")
    }
}
