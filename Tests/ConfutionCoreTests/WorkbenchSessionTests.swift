import Foundation
import Testing
@testable import ConfutionCore

private actor ControlledScanner: ProjectScanning {
    private var continuations: [String: CheckedContinuation<ProjectSnapshot, any Error>] = [:]
    private var arrivals: [String: CheckedContinuation<Void, Never>] = [:]

    func scan(root: URL, options: ScanOptions) async throws -> ProjectSnapshot {
        try await withCheckedThrowingContinuation { continuation in
            continuations[root.lastPathComponent] = continuation
            arrivals.removeValue(forKey: root.lastPathComponent)?.resume()
        }
    }

    func waitForScan(_ name: String) async {
        if continuations[name] != nil { return }
        await withCheckedContinuation { arrivals[name] = $0 }
    }

    func finish(_ name: String) {
        continuations.removeValue(forKey: name)?.resume(returning: .init(root: URL(fileURLWithPath: "/\(name)"), files: [], skippedPaths: []))
    }
}

struct WorkbenchSessionTests {
    @Test @MainActor func staleScanCannotReplaceNewResult() async {
        let scanner = ControlledScanner()
        let session = WorkbenchSession(scanner: scanner)
        let first = Task { await session.scan(root: URL(fileURLWithPath: "/First")) }
        await scanner.waitForScan("First")
        let second = Task { await session.scan(root: URL(fileURLWithPath: "/Second")) }
        await scanner.waitForScan("Second")
        await scanner.finish("Second")
        let secondOutcome = await second.value
        await scanner.finish("First")
        let firstOutcome = await first.value
        #expect(firstOutcome == .cancelled)
        #expect(secondOutcome == .succeeded)
        #expect(session.snapshot?.root.lastPathComponent == "Second")
        #expect(session.isScanning == false)
    }

    @Test @MainActor func cancelReturnsToIdle() async {
        let scanner = ControlledScanner()
        let session = WorkbenchSession(scanner: scanner)
        let task = Task { await session.scan(root: URL(fileURLWithPath: "/First")) }
        await scanner.waitForScan("First")
        session.cancel()
        #expect(session.isScanning == false)
        await scanner.finish("First")
        await task.value
        #expect(session.snapshot == nil)
    }

    @Test func unimplementedToolIsExplicit() {
        #expect(ToolModule.allCases.count == 11)
        #expect(ToolModule.fullRefactor.isImplemented == false)
        #expect(ToolModule.fullRefactor.availabilityLabel == "待实现")
        #expect(ToolModule.project.isImplemented)
    }
}
