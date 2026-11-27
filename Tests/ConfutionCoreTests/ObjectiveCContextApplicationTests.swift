import Foundation
import Testing
@testable import ConfutionCore

struct ObjectiveCContextApplicationTests {
    @Test func discardDuringSuspendedPreparationOrConfirmationNeverWrites() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let (snapshot, candidates) = try await fixture(project)
        for confirming in [false, true] {
            let barrier = ContextApplicationBarrier()
            let gate = ObjectiveCContextApplication(store: ChangeStore(storageDirectory: storage.url), validateContext: { snapshot, candidates in
                await barrier.pauseIfArmed()
                return try await ObjectiveCContextValidator().validate(snapshot: snapshot, candidates: candidates)
            })
            if confirming {
                let approval = try await gate.prepare(snapshot: snapshot, candidates: candidates)
                await barrier.arm()
                let task = Task { try await gate.confirm(id: approval.id) }
                await barrier.waitUntilPaused()
                await gate.discard(id: approval.id)
                await barrier.resume()
                await #expect(throws: ProviderError.invalidConfiguration) { try await task.value }
            } else {
                await barrier.arm()
                let task = Task { try await gate.prepare(snapshot: snapshot, candidates: candidates) }
                await barrier.waitUntilPaused()
                await gate.discard(id: UUID())
                await barrier.resume()
                await #expect(throws: ProviderError.invalidConfiguration) { try await task.value }
            }
            for file in snapshot.files {
                #expect(FileDigest.sha256(try Data(contentsOf: project.url.appendingPathComponent(file.relativePath))) == file.sha256)
            }
            #expect(try await ChangeStore(storageDirectory: storage.url).pendingTransactions().isEmpty)
        }
    }

    @Test func replacementRootWithIdenticalSourcesCannotReuseApproval() async throws {
        let parent = try TestDirectory(), storage = try TestDirectory()
        defer { parent.remove(); storage.remove() }
        let root = parent.url.appendingPathComponent("Project")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let source = "@interface Engine\n- (int)answer;\n@end\n@implementation Engine\n- (int)answer { return 42; }\n@end\n"
        try Data(source.utf8).write(to: root.appendingPathComponent("A.m"))
        let snapshot = try await ProjectScanner().scan(root: root)
        let candidates = try await ObjectiveCSymbolTool().generateContext(snapshot: snapshot, prefix: "cf_").candidates
        let gate = ObjectiveCContextApplication(store: ChangeStore(storageDirectory: storage.url))
        let approval = try await gate.prepare(snapshot: snapshot, candidates: candidates)
        try FileManager.default.moveItem(at: root, to: parent.url.appendingPathComponent("Original"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        try Data(source.utf8).write(to: root.appendingPathComponent("A.m"))
        await #expect(throws: ChangeError.self) { try await gate.confirm(id: approval.id) }
        #expect(try Data(contentsOf: root.appendingPathComponent("A.m")) == Data(source.utf8))
    }

    private func fixture(_ project: TestDirectory) async throws -> (ProjectSnapshot, [RefactorCandidate]) {
        try project.write("A.h", "@interface Engine\n- (int)answer;\n@end\n")
        try project.write("A.m", "#import \"A.h\"\n@implementation Engine\n- (int)answer { return 42; }\n@end\n")
        try project.write("Use.m", "#import \"A.h\"\nint use(void) { return 42; }\n")
        let snapshot = try await ProjectScanner().scan(root: project.url)
        let candidates = try await ObjectiveCSymbolTool().generateContext(snapshot: snapshot, prefix: "cf_").candidates
        return (snapshot, candidates)
    }

    @Test func reviewedContextAppliesOnceAndRestoresHeadersWithoutImplicitWrites() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let (snapshot, candidates) = try await fixture(project)
        let store = ChangeStore(storageDirectory: storage.url)
        let gate = ObjectiveCContextApplication(store: store)
        let approval = try await gate.prepare(snapshot: snapshot, candidates: candidates)
        #expect(approval.previews.map(\.relativePath).sorted() == ["A.h", "A.m"])
        for file in snapshot.files {
            #expect(FileDigest.sha256(try Data(contentsOf: project.url.appendingPathComponent(file.relativePath))) == file.sha256)
        }
        let id = try await gate.confirm(id: approval.id)
        for candidate in candidates {
            #expect(try Data(contentsOf: project.url.appendingPathComponent(candidate.replacement.relativePath)) == candidate.replacement.replacement)
        }
        await #expect(throws: ProviderError.invalidConfiguration) { try await gate.confirm(id: approval.id) }
        try await store.restore(transactionID: id)
        for file in snapshot.files {
            #expect(FileDigest.sha256(try Data(contentsOf: project.url.appendingPathComponent(file.relativePath))) == file.sha256)
        }
        let discarded = try await gate.prepare(snapshot: snapshot, candidates: candidates)
        await gate.discard(id: discarded.id)
        await #expect(throws: ProviderError.invalidConfiguration) { try await gate.confirm(id: discarded.id) }
    }

    @Test func changedUnmodifiedContextInvalidOverlayAndCancellationCannotAuthorizeWrites() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let (snapshot, candidates) = try await fixture(project)
        let store = ChangeStore(storageDirectory: storage.url)
        let gate = ObjectiveCContextApplication(store: store)
        let approval = try await gate.prepare(snapshot: snapshot, candidates: candidates)
        try project.write("Use.m", "#import \"A.h\"\nint use(void) { return 43; }\n")
        await #expect(throws: ChangeError.self) { try await gate.confirm(id: approval.id) }
        for file in snapshot.files where file.relativePath != "Use.m" {
            #expect(FileDigest.sha256(try Data(contentsOf: project.url.appendingPathComponent(file.relativePath))) == file.sha256)
        }
        #expect(try await store.pendingTransactions().isEmpty)
        let (fresh, items) = try await fixture(project)
        let old = try await gate.prepare(snapshot: fresh, candidates: items)
        let header = try #require(items.first { $0.replacement.relativePath == "A.h" })
        let invalid = RefactorCandidate(replacement: .init(relativePath: "A.h", expectedOriginalSHA256: header.replacement.expectedOriginalSHA256,
            replacement: Data("@interface Engine\n- (void)answer;\n@end\n".utf8)), provenance: header.provenance)
        await #expect(throws: SwiftSymbolError.compilerFailure) { try await gate.prepare(snapshot: fresh, candidates: [invalid]) }
        await #expect(throws: ProviderError.invalidConfiguration) { try await gate.confirm(id: old.id) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await gate.prepare(snapshot: fresh, candidates: items)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

private actor ContextApplicationBarrier {
    private var armed = false
    private var paused = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var release: CheckedContinuation<Void, Never>?

    func arm() { armed = true }
    func pauseIfArmed() async {
        guard armed else { return }
        armed = false
        await withCheckedContinuation { continuation in
            release = continuation
            paused = true
            waiter?.resume(); waiter = nil
        }
    }
    func waitUntilPaused() async {
        if paused { return }
        await withCheckedContinuation { waiter = $0 }
    }
    func resume() { release?.resume(); release = nil }
}
