import Foundation
import Testing
@testable import ConfutionCore

struct PodSpecRenameTests {
    @Test func podspecFileRenameFollowsLogicalRenameAndRestoresDurably() async throws {
        let project = try TestDirectory(), storage = try TestDirectory(), backups = try TestDirectory()
        defer { project.remove(); storage.remove(); backups.remove() }
        try project.write("Podfile", "pod 'Kit', :path => 'LocalPods/Kit'\n")
        try project.write("LocalPods/Kit/Kit.podspec", "Pod::Spec.new do |s|\n  s.name = 'Kit'\nend\n")
        try project.write("LocalPods/Kit/Sources/A.swift", "let answer = 42\n")
        let tool = PodPathMoveTool(storageDirectory: storage.url)
        // Before the logical rename the Podfile/spec still name Kit: nothing to make consistent.
        await #expect(throws: (any Error).self) {
            try await tool.prepareSpecRename(root: project.url, localPath: "LocalPods/Kit", oldName: "Kit", newName: "NewKit")
        }
        let logical = PodRenameTool(store: ChangeStore(storageDirectory: backups.url))
        _ = try await logical.confirm(id: try await logical.prepare(root: project.url, oldName: "Kit", newName: "NewKit").id)
        #expect(try String(contentsOf: project.url.appendingPathComponent("Podfile"), encoding: .utf8) == "pod 'NewKit', :path => 'LocalPods/Kit'\n")

        for (path, old, new) in [("LocalPods/Kit", "Kit", "Other"), ("LocalPods/Missing", "Kit", "NewKit"),
                                 ("LocalPods/Kit", "Kit", "Kit"), ("../Kit", "Kit", "NewKit"), ("LocalPods/Kit", "Kit", "New-Kit")] {
            await #expect(throws: (any Error).self) { try await tool.prepareSpecRename(root: project.url, localPath: path, oldName: old, newName: new) }
        }
        try project.write("LocalPods/Kit/NewKit.podspec", "occupied\n")
        await #expect(throws: (any Error).self) {
            try await tool.prepareSpecRename(root: project.url, localPath: "LocalPods/Kit", oldName: "Kit", newName: "NewKit")
        }
        try FileManager.default.removeItem(at: project.url.appendingPathComponent("LocalPods/Kit/NewKit.podspec"))

        let stale = try await tool.prepareSpecRename(root: project.url, localPath: "LocalPods/Kit", oldName: "Kit", newName: "NewKit")
        try project.write("LocalPods/Kit/Kit.podspec", "Pod::Spec.new do |s|\n  s.name = 'NewKit'\n  s.version = '2'\nend\n")
        await #expect(throws: (any Error).self) { try await tool.confirm(id: stale.id) }
        try project.write("LocalPods/Kit/Kit.podspec", "Pod::Spec.new do |s|\n  s.name = 'NewKit'\nend\n")

        let approval = try await tool.prepareSpecRename(root: project.url, localPath: "LocalPods/Kit", oldName: "Kit", newName: "NewKit")
        #expect(approval.source == "LocalPods/Kit/Kit.podspec")
        #expect(approval.destination == "LocalPods/Kit/NewKit.podspec")
        #expect(FileManager.default.fileExists(atPath: project.url.appendingPathComponent("LocalPods/Kit/Kit.podspec").path))
        let id = try await tool.confirm(id: approval.id)
        #expect(!FileManager.default.fileExists(atPath: project.url.appendingPathComponent("LocalPods/Kit/Kit.podspec").path))
        #expect(try String(contentsOf: project.url.appendingPathComponent("LocalPods/Kit/NewKit.podspec"), encoding: .utf8).contains("s.name = 'NewKit'"))
        let journal = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: storage.url.appendingPathComponent(id.uuidString + ".json"))) as? [String: Any])
        #expect(journal["schemaVersion"] as? Int == 3)

        let reopened = PodPathMoveTool(storageDirectory: storage.url)
        #expect(try await reopened.pendingTransactionSummaries().map(\.destination) == ["LocalPods/Kit/NewKit.podspec"])
        try project.write("LocalPods/Kit/NewKit.podspec", "external edit\n")
        await #expect(throws: (any Error).self) { try await reopened.restore(transactionID: id) }
        #expect(!FileManager.default.fileExists(atPath: project.url.appendingPathComponent("LocalPods/Kit/Kit.podspec").path))
        try project.write("LocalPods/Kit/NewKit.podspec", "Pod::Spec.new do |s|\n  s.name = 'NewKit'\nend\n")
        try await reopened.restore(transactionID: id)
        try await reopened.restore(transactionID: id)
        #expect(try String(contentsOf: project.url.appendingPathComponent("LocalPods/Kit/Kit.podspec"), encoding: .utf8).contains("s.name = 'NewKit'"))
        #expect(!FileManager.default.fileExists(atPath: project.url.appendingPathComponent("LocalPods/Kit/NewKit.podspec").path))
        #expect(try await reopened.pendingTransactions().isEmpty)
    }

    @Test func interruptedSpecRenameRecoversFromEitherLocation() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("Podfile", "pod 'NewKit', :path => 'Kit'\n")
        try project.write("Kit/Kit.podspec", "Pod::Spec.new do |s|\n  s.name = 'NewKit'\nend\n")
        enum Interrupted: Error { case simulated }
        let tool = PodPathMoveTool(storageDirectory: storage.url, afterMove: { throw Interrupted.simulated })
        let approval = try await tool.prepareSpecRename(root: project.url, localPath: "Kit", oldName: "Kit", newName: "NewKit")
        await #expect(throws: Interrupted.simulated) { try await tool.confirm(id: approval.id) }
        let reopened = PodPathMoveTool(storageDirectory: storage.url)
        let id = try #require(try await reopened.pendingTransactions().first)
        try project.write("Kit/Kit.podspec", "squatter\n")
        await #expect(throws: (any Error).self) { try await reopened.restore(transactionID: id) }
        #expect(try String(contentsOf: project.url.appendingPathComponent("Kit/Kit.podspec"), encoding: .utf8) == "squatter\n")
        try FileManager.default.removeItem(at: project.url.appendingPathComponent("Kit/Kit.podspec"))
        try await reopened.restore(transactionID: id)
        #expect(FileManager.default.fileExists(atPath: project.url.appendingPathComponent("Kit/Kit.podspec").path))
        #expect(!FileManager.default.fileExists(atPath: project.url.appendingPathComponent("Kit/NewKit.podspec").path))
    }
}
