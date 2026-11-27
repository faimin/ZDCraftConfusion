import Foundation
import Testing
@testable import ConfutionCore

struct PodRenameTests {
    @Test func podMoveJournalStorageIsPrivateAndReplacedRootCannotRestore() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("Podfile", "pod 'Kit', :path => 'Kit'\n")
        try project.write("Kit/Kit.podspec", "spec bytes\n")
        let tool = PodPathMoveTool(storageDirectory: storage.url)
        let approval = try await tool.prepare(root: project.url, source: "Kit", destination: "MovedKit")
        let id = try await tool.confirm(id: approval.id)
        let permissions = try FileManager.default.attributesOfItem(atPath: storage.url.path)[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o700)
        let journal = storage.url.appendingPathComponent(id.uuidString + ".json")
        #expect((try FileManager.default.attributesOfItem(atPath: journal.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let retained = project.url.appendingPathExtension("retained")
        try FileManager.default.moveItem(at: project.url, to: retained)
        defer { try? FileManager.default.removeItem(at: retained) }
        try project.write("Podfile", "pod 'Kit', :path => 'MovedKit'\n")
        try project.write("MovedKit/Kit.podspec", "spec bytes\n")
        await #expect(throws: (any Error).self) { try await tool.restore(transactionID: id) }
        #expect(!FileManager.default.fileExists(atPath: project.url.appendingPathComponent("Kit").path))
        #expect(try String(contentsOf: project.url.appendingPathComponent("Podfile"), encoding: .utf8) == "pod 'Kit', :path => 'MovedKit'\n")
    }

    @Test func podMoveRefusesStaleTreesSymlinksOccupiedTargetsAndTamperedJournals() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("Podfile", "pod 'Kit', :path => 'Kit'\n")
        try project.write("Kit/Kit.podspec", "spec bytes\n")
        let tool = PodPathMoveTool(storageDirectory: storage.url)
        for destination in ["../Outside", "kit", "Kit/Sub"] {
            await #expect(throws: (any Error).self) { try await tool.prepare(root: project.url, source: "Kit", destination: destination) }
        }
        let stale = try await tool.prepare(root: project.url, source: "Kit", destination: "MovedKit")
        try project.write("Kit/new.swift", "external addition\n")
        await #expect(throws: (any Error).self) { try await tool.confirm(id: stale.id) }
        try FileManager.default.removeItem(at: project.url.appendingPathComponent("Kit/new.swift"))
        try FileManager.default.createSymbolicLink(atPath: project.url.appendingPathComponent("Kit/link").path, withDestinationPath: "Kit.podspec")
        await #expect(throws: (any Error).self) { try await tool.prepare(root: project.url, source: "Kit", destination: "MovedKit") }
        try FileManager.default.removeItem(at: project.url.appendingPathComponent("Kit/link"))
        let occupied = try await tool.prepare(root: project.url, source: "Kit", destination: "MovedKit")
        try project.write("MovedKit/keep", "external target\n")
        await #expect(throws: (any Error).self) { try await tool.confirm(id: occupied.id) }
        #expect(try String(contentsOf: project.url.appendingPathComponent("MovedKit/keep"), encoding: .utf8) == "external target\n")
        try FileManager.default.removeItem(at: project.url.appendingPathComponent("MovedKit/keep"))
        try FileManager.default.removeItem(at: project.url.appendingPathComponent("MovedKit"))
        let approval = try await tool.prepare(root: project.url, source: "Kit", destination: "MovedKit")
        let id = try await tool.confirm(id: approval.id)
        let journalURL = storage.url.appendingPathComponent(id.uuidString + ".json")
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: journalURL)) as? [String: Any])
        json["schemaVersion"] = 99
        try JSONSerialization.data(withJSONObject: json).write(to: journalURL)
        await #expect(throws: (any Error).self) { try await tool.restore(transactionID: id) }
        #expect(!FileManager.default.fileExists(atPath: project.url.appendingPathComponent("Kit").path))
    }

    @Test func interruptedPodMoveReopensAndRefusesExternalChangesBeforeRecovery() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("Podfile", "pod 'Kit', :path => 'Kit'\n")
        try project.write("Kit/Kit.podspec", "Pod::Spec.new do |s|\n  s.name = 'Kit'\nend\n")
        try project.write("Kit/Sources/A.swift", "let answer = 42\n")
        enum Interrupted: Error { case simulated }
        let tool = PodPathMoveTool(storageDirectory: storage.url, afterMove: { throw Interrupted.simulated })
        let approval = try await tool.prepare(root: project.url, source: "Kit", destination: "MovedKit")
        await #expect(throws: Interrupted.simulated) { try await tool.confirm(id: approval.id) }
        let reopened = PodPathMoveTool(storageDirectory: storage.url)
        let id = try #require(try await reopened.pendingTransactions().first)
        try project.write("MovedKit/Sources/A.swift", "external edit\n")
        await #expect(throws: (any Error).self) { try await reopened.restore(transactionID: id) }
        #expect(!FileManager.default.fileExists(atPath: project.url.appendingPathComponent("Kit").path))
        #expect(try String(contentsOf: project.url.appendingPathComponent("Podfile"), encoding: .utf8) == "pod 'Kit', :path => 'Kit'\n")
        try project.write("MovedKit/Sources/A.swift", "let answer = 42\n")
        try project.write("Kit/occupied", "do not overwrite")
        await #expect(throws: (any Error).self) { try await reopened.restore(transactionID: id) }
        try FileManager.default.removeItem(at: project.url.appendingPathComponent("Kit/occupied"))
        try FileManager.default.removeItem(at: project.url.appendingPathComponent("Kit"))
        try await reopened.restore(transactionID: id)
        #expect(try String(contentsOf: project.url.appendingPathComponent("Kit/Sources/A.swift"), encoding: .utf8) == "let answer = 42\n")
        #expect(try await reopened.pendingTransactions().isEmpty)
    }

    @Test func localPodDirectoryMoveReviewsAppliesAndRestoresDurably() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("Podfile", "pod 'Kit', :path => 'Kit'\n")
        try project.write("Kit/Kit.podspec", "Pod::Spec.new do |s|\n  s.name = 'Kit'\nend\n")
        let tool = PodPathMoveTool(storageDirectory: storage.url)
        let approval = try await tool.prepare(root: project.url, source: "Kit", destination: "RenamedKit")
        #expect(approval.source == "Kit")
        #expect(approval.destination == "RenamedKit")
        #expect(approval.previews.count == 1)
        #expect(approval.previews.first?.replacement == Data("pod 'Kit', :path => 'RenamedKit'\n".utf8))
        #expect(FileManager.default.fileExists(atPath: project.url.appendingPathComponent("Kit").path))
        let transaction = try await tool.confirm(id: approval.id)
        #expect(!FileManager.default.fileExists(atPath: project.url.appendingPathComponent("Kit").path))
        #expect(FileManager.default.fileExists(atPath: project.url.appendingPathComponent("RenamedKit/Kit.podspec").path))
        #expect(try Data(contentsOf: project.url.appendingPathComponent("Podfile")) == Data("pod 'Kit', :path => 'RenamedKit'\n".utf8))
        let reopened = PodPathMoveTool(storageDirectory: storage.url)
        #expect(try await reopened.pendingTransactions() == [transaction])
        try await reopened.restore(transactionID: transaction)
        try await reopened.restore(transactionID: transaction)
        #expect(try Data(contentsOf: project.url.appendingPathComponent("Podfile")) == Data("pod 'Kit', :path => 'Kit'\n".utf8))
        #expect(FileManager.default.fileExists(atPath: project.url.appendingPathComponent("Kit/Kit.podspec").path))
        #expect(!FileManager.default.fileExists(atPath: project.url.appendingPathComponent("RenamedKit").path))
    }

    @Test(arguments: [false, true]) func discardDuringConfirmationPreflightCannotWriteOrRepublishApproval(duringConfirmation: Bool) async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("Podfile", "pod 'Kit', :path => 'Kit'\n")
        try project.write("Kit/Kit.podspec", "Pod::Spec.new do |s|\n  s.name = 'Kit'\nend\n")
        let store = ChangeStore(storageDirectory: storage.url)
        let barrier = PodPreviewBarrier()
        let tool = PodRenameTool(store: store, preview: { changes in
            let result = try await store.preview(changes, maxFileBytes: 1_048_576, maxTotalBytes: 16 * 1_048_576)
            await barrier.pauseIfArmed()
            return result
        })
        let approval = try await tool.prepare(root: project.url, oldName: "Kit", newName: "NewKit")
        await barrier.arm()
        let task = Task {
            if duringConfirmation { _ = try await tool.confirm(id: approval.id) }
            else { _ = try await tool.prepare(root: project.url, oldName: "Kit", newName: "NewKit") }
        }
        await barrier.waitUntilPaused()
        await tool.discard(id: approval.id)
        await barrier.resume()
        await #expect(throws: (any Error).self) { try await task.value }
        for preview in approval.previews {
            #expect(try Data(contentsOf: project.url.appendingPathComponent(preview.relativePath)) == preview.original)
        }
        #expect(try await store.pendingTransactions().isEmpty)
        await #expect(throws: (any Error).self) { try await tool.confirm(id: approval.id) }
        let fresh = try await tool.prepare(root: project.url, oldName: "Kit", newName: "NewKit")
        let transaction = try await tool.confirm(id: fresh.id)
        try await store.restore(transactionID: transaction)
    }

    @Test func newReferencesAndConflictingSpecStructureBlockConfirmation() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("Podfile", "pod 'Kit', :path => 'Kit'\n")
        try project.write("Kit/Kit.podspec", "Pod::Spec.new do |s|\n  s.name = 'Kit'\nend\n")
        try FileManager.default.createDirectory(at: project.url.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let tool = PodRenameTool(store: ChangeStore(storageDirectory: storage.url))
        let approval = try await tool.prepare(root: project.url, oldName: "Kit", newName: "NewKit")
        try project.write("module.modulemap", "module Kit {}\n")
        await #expect(throws: (any Error).self) { try await tool.confirm(id: approval.id) }
        #expect(try String(contentsOf: project.url.appendingPathComponent("Podfile"), encoding: .utf8) == "pod 'Kit', :path => 'Kit'\n")
        try FileManager.default.removeItem(at: project.url.appendingPathComponent("module.modulemap"))
        for spec in ["Pod::Spec.new do |s|\ns.name = 'Kit'\ns.name = 'Other'\nend\n", "Pod::Spec.new do |s|\ns.name = 'Kit'\ns.module_name = 'Stable'\nend\n", "Pod::Spec.new do |s|\nend\ns.name = 'Kit'\n"] {
            try project.write("Kit/Kit.podspec", spec)
            await #expect(throws: (any Error).self) { try await tool.prepare(root: project.url, oldName: "Kit", newName: "NewKit") }
        }
    }
    @Test func literalLocalPodRenameReviewsAppliesAndRestoresWithoutRemoteWrites() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("Podfile", "platform :ios, '15.0'\ntarget 'Demo' do\n  pod 'LocalKit', :path => 'LocalKit'\n  pod 'RemoteKit', '~> 1.0'\nend\n")
        try project.write("LocalKit/LocalKit.podspec", "Pod::Spec.new do |s|\n  s.name = 'LocalKit'\n  s.version = '1.0.0'\n  s.source_files = 'Sources/**/*.{h,m,swift}'\nend\n")
        try project.write("App.swift", "import LocalKit\nlet value = 42\n")
        let store = ChangeStore(storageDirectory: storage.url)
        let tool = PodRenameTool(store: store)
        let approval = try await tool.prepare(root: project.url, oldName: "LocalKit", newName: "RenamedKit")
        #expect(approval.previews.count == 3)
        #expect(approval.localPath == "LocalKit")
        #expect(try String(contentsOf: project.url.appendingPathComponent("App.swift"), encoding: .utf8).contains("import LocalKit"))
        let id = try await tool.confirm(id: approval.id)
        let podfile = try String(contentsOf: project.url.appendingPathComponent("Podfile"), encoding: .utf8)
        #expect(podfile.contains("pod 'RenamedKit', :path => 'LocalKit'"))
        #expect(podfile.contains("pod 'RemoteKit', '~> 1.0'"))
        #expect(try String(contentsOf: project.url.appendingPathComponent("App.swift"), encoding: .utf8).contains("import RenamedKit"))
        await #expect(throws: (any Error).self) { try await tool.confirm(id: approval.id) }
        try await store.restore(transactionID: id)
        for preview in approval.previews { #expect(try Data(contentsOf: project.url.appendingPathComponent(preview.relativePath)) == preview.original) }
    }

    @Test func dynamicRubyRemotePathAndConflictingNamesAreRefused() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        let tool = PodRenameTool(store: ChangeStore(storageDirectory: storage.url))
        for declaration in ["pod 'Kit', :git => 'https://example.invalid/Kit.git'", "pod 'Kit', :path => ENV['KIT']", "pod 'Kit', :path => '../Kit'"] {
            try project.write("Podfile", declaration + "\n")
            await #expect(throws: (any Error).self) { try await tool.prepare(root: project.url, oldName: "Kit", newName: "NewKit") }
        }
    }
}

private actor PodPreviewBarrier {
    private var armed = false
    private var paused = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var release: CheckedContinuation<Void, Never>?
    func arm() { armed = true }
    func pauseIfArmed() async {
        guard armed else { return }
        armed = false
        await withCheckedContinuation { continuation in
            release = continuation; paused = true
            waiter?.resume(); waiter = nil
        }
    }
    func waitUntilPaused() async {
        if paused { return }
        await withCheckedContinuation { waiter = $0 }
    }
    func resume() { release?.resume(); release = nil; paused = false }
}
