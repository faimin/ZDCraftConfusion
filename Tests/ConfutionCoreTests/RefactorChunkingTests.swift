import Foundation
import Testing
@testable import ConfutionCore

private actor ChunkBackend: ModelBackend {
    private(set) var requests: [GenerationRequest] = []
    let transform: @Sendable (String) -> String
    init(transform: @escaping @Sendable (String) -> String) { self.transform = transform }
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
        return transform(request.input)
    }
}

struct RefactorChunkingTests {
    @Test func validationAndProvenanceBinding() throws {
        #expect(RefactorChunking.none.maxChunkBytes == nil)
        #expect(RefactorChunking.none.templateVersion(base: "refactor-v1") == "refactor-v1")
        #expect(throws: RefactorChunkingError.invalidBudget) { try RefactorChunking(maxChunkBytes: 255) }
        #expect(throws: RefactorChunkingError.invalidBudget) { try RefactorChunking(maxChunkBytes: 1_048_577) }
        let chunking = try RefactorChunking(maxChunkBytes: 4096)
        #expect(chunking.templateVersion(base: "refactor-v1") == "refactor-v1+chunk-4096-v1")
    }

    @Test func swiftSplitsOnlyAtTopLevelBoundariesOutsideCommentsAndStrings() throws {
        let imports = "import Foundation\n\n"
        let classDecl = """
        // Doc comment } stays with its declaration
        @objc
        final class First: NSObject {
            let brace = "}"
            let multi = \"\"\"
            }
            \"\"\"
            /* { nested /* } */ still comment { */
            func run() { print("\\(brace + "}")") }
        }

        """
        let second = """
        struct Second {
            let raw = #"} " still raw"#
            func value() -> Int { 2 }
        }

        """
        let third = """
        func third() -> Int {
            return 3
        }

        """
        let first = imports + classDecl
        let source = first + second + third
        #expect(RefactorChunking.segments(source, relativePath: "A.swift") == [imports, classDecl, second, third])
        let chunks = try RefactorChunking.plan(source, relativePath: "A.swift", maxChunkBytes: max(first.utf8.count, second.utf8.count + third.utf8.count))
        #expect(chunks.joined() == source)
        #expect(chunks == [first, second + third])
        #expect(throws: RefactorFailureKind.chunkLimit) {
            try RefactorChunking.plan(source, relativePath: "A.swift", maxChunkBytes: classDecl.utf8.count - 1)
        }
        #expect(try RefactorChunking.plan(source, relativePath: "A.swift", maxChunkBytes: source.utf8.count) == [source])
        #expect(RefactorChunking.segments(source, relativePath: "notes.txt") == nil)
        #expect(throws: RefactorFailureKind.chunkLimit) {
            try RefactorChunking.plan(source, relativePath: "notes.txt", maxChunkBytes: 256)
        }
    }

    @Test func objectiveCAndDartBoundaries() throws {
        let header = """
        #import "A.h"
        #if DEBUG
        static int flag = 1;

        static int other = 2;
        #endif

        """
        let impl = """
        @implementation A
        - (void)run { char c = '}'; NSString *s = @"{"; }
        @end

        """
        #expect(RefactorChunking.segments(header + impl, relativePath: "A.m") == [header, impl])

        let a = """
        String label(Map m) => '${m['}']} and ${"{"}';

        """
        let b = """
        class B {
          final r = r'raw \\' + '}';
          int get v => 1;
        }

        """
        #expect(RefactorChunking.segments(a + b, relativePath: "a.dart") == [a, b])
    }

    @Test func ambiguousSwiftSlashRefusesAndObjectiveCEndStaysAttachedAcrossBlankLines() throws {
        // A bare `/` that may open a regex literal could hide braces: refuse rather than guess.
        #expect(RefactorChunking.segments("struct P {\n    let r = /}/\n    func f() {}\n}\n", relativePath: "P.swift") == nil)
        #expect(RefactorChunking.segments("let r = #/a}b/#\n", relativePath: "P.swift") == nil)
        let division = "func half(_ x: Int) -> Int {\n    x / 2\n}\n\nfunc third(_ x: Int) -> Int { x /= 3; return x }\n"
        #expect(RefactorChunking.segments(division, relativePath: "D.swift")?.joined() == division)
        let oc = "@implementation A\n- (void)a {\n}\n\n@end\n"
        #expect(RefactorChunking.segments(oc, relativePath: "A.m") == [oc])
    }

    @Test func coordinatorSendsChunksInOrderAndKeepsSmallFilesLegacy() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let partOne = "func alpha() -> Int {\n    return 1 // " + String(repeating: "a", count: 200) + "\n}\n\n"
        let partTwo = "func beta() -> Int {\n    keepMe()\n    return 2 // " + String(repeating: "b", count: 200) + "\n}\n"
        try directory.write("Large.swift", partOne + partTwo)
        try directory.write("Small.swift", "func small() {}\n")
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        let backend = ChunkBackend { input in input.replacingOccurrences(of: "return", with: "return /*r*/") }
        let chunking = try RefactorChunking(maxChunkBytes: 256)
        let protection = try RefactorProtection(symbols: ["keepMe"])
        let result = try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["Large.swift", "Small.swift"], backend: backend,
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"), protection: protection, chunking: chunking)
        #expect(result.failures.isEmpty)
        let large = try #require(result.candidates.first { $0.replacement.relativePath == "Large.swift" })
        #expect(String(decoding: large.replacement.replacement, as: UTF8.self) == (partOne + partTwo).replacingOccurrences(of: "return", with: "return /*r*/"))
        let requests = await backend.requests
        #expect(requests.map(\.input) == [partOne, partTwo, "func small() {}\n"])
        #expect(requests[0].systemPrompt.contains("part 1 of 2"))
        #expect(!requests[0].systemPrompt.contains("keepMe"))
        #expect(requests[1].systemPrompt.contains("part 2 of 2"))
        #expect(requests[1].systemPrompt.hasSuffix("Protected identifiers (keep every occurrence spelled exactly): keepMe"))
        #expect(requests[2].systemPrompt == RefactorCoordinator.systemPrompt)
    }

    @Test func coordinatorRefusesUnsplittableOrLosingChunksBeforeRetainingPartialOutput() async throws {
        let directory = try TestDirectory()
        defer { directory.remove() }
        let huge = "func huge() {\n" + String(repeating: "    let x = 1\n", count: 40) + "}\n"
        let partOne = "func alpha() {\n    // " + String(repeating: "a", count: 220) + "\n}\n\n"
        let partTwo = "func beta() {\n    keepMe()\n}\n"
        try directory.write("Huge.swift", huge)
        try directory.write("Split.swift", partOne + partTwo)
        let snapshot = try await ProjectScanner().scan(root: directory.url, options: .init())
        let backend = ChunkBackend { input in input.replacingOccurrences(of: "keepMe", with: "renamed") }
        let result = try await RefactorCoordinator().generate(snapshot: snapshot, paths: ["Huge.swift", "Split.swift"], backend: backend,
            provenance: .init(providerID: UUID(), modelID: "fixture", templateVersion: "v1"),
            protection: try RefactorProtection(symbols: ["keepMe"]), chunking: try RefactorChunking(maxChunkBytes: 256))
        #expect(result.candidates.isEmpty)
        #expect(result.failures.map(\.kind) == [.chunkLimit, .protectedSymbolChanged])
        #expect(await backend.requests.map(\.input) == [partOne, partTwo])
    }

    @Test func cloudGateBindsChunkingToProvenanceAndCheckpointResume() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("A.swift", "func a() {}\n")
        try project.write("B.swift", "func b() {}\n")
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "fixture")
        let gate = RefactorConsentGate(checkpointStore: RefactorCheckpointStore(directory: storage.url))
        let chunking = try RefactorChunking(maxChunkBytes: 8192)
        let approval = try await gate.prepare(snapshot: snapshot, paths: ["A.swift", "B.swift"], provider: provider,
            saveCheckpoint: true, chunking: chunking)
        #expect(approval.chunking == chunking)
        let backend = ChunkBackend { $0 == "func a() {}\n" ? "func a2() {}\n" : "" }
        let result = try await gate.confirm(id: approval.id, backend: backend)
        #expect(result.candidates.map(\.provenance.templateVersion) == ["refactor-v1+chunk-8192-v1"])
        let id = try #require(result.checkpointID)
        await #expect(throws: (any Error).self) {
            _ = try await gate.prepareResume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], provider: provider)
        }
        let resumed = try await gate.prepareResume(id: id, snapshot: snapshot, paths: ["A.swift", "B.swift"], provider: provider, chunking: chunking)
        #expect(resumed.paths == ["B.swift"])
        #expect(resumed.chunking == chunking)
    }

    @Test func weightedAndStagedGatesForwardChunking() async throws {
        let project = try TestDirectory()
        defer { project.remove() }
        try project.write("A.swift", "func a() {}\n")
        let snapshot = try await ProjectScanner().scan(root: project.url, options: .init())
        let provider = ProviderConfiguration(name: "Fixture", kind: .lmStudio, baseURL: URL(string: "http://localhost:1234/v1")!, modelID: "fixture")
        let chunking = try RefactorChunking(maxChunkBytes: 4096)
        let weighted = WeightedRefactorConsentGate()
        let approval = try await weighted.prepare(snapshot: snapshot, paths: ["A.swift"], providers: [.init(provider: provider, weight: 1)], chunking: chunking)
        #expect(approval.chunking == chunking)
        let backend = ChunkBackend { _ in "func a2() {}\n" }
        let result = try await weighted.confirm(id: approval.id, backends: [provider.id: backend])
        #expect(result.candidates.map(\.provenance.templateVersion) == ["refactor-v1+chunk-4096-v1"])

        let partOne = "func alpha() {\n    // " + String(repeating: "a", count: 220) + "\n}\n\n"
        let partTwo = "func beta() {}\n"
        let staged = StagedCandidateGate(read: { _, path in
            GitIndexBlob(relativePath: path, objectID: String(repeating: "c", count: 40), data: Data((partOne + partTwo).utf8))
        })
        let consent = try await staged.prepare(root: URL(fileURLWithPath: "/synthetic"), relativePath: "A.swift", provider: provider,
            chunking: try RefactorChunking(maxChunkBytes: 256))
        let stagedBackend = ChunkBackend { $0 }
        let candidate = try await staged.confirm(id: consent.id, backend: stagedBackend)
        #expect(await stagedBackend.requests.map(\.input) == [partOne, partTwo])
        #expect(candidate.replacement == Data((partOne + partTwo).utf8))
        #expect(candidate.provenance.templateVersion == "refactor-v1-index+chunk-256-v1")
    }
}
