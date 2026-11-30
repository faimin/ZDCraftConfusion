import Foundation
import Testing
@testable import ConfutionCore

struct PodNestedMoveTests {
    @Test func nestedLocalPodDirectoryMoveBindsParentsAndRestoresDurably() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("Podfile", "pod 'Kit', :path => 'LocalPods/Kit'\n")
        try project.write("LocalPods/Kit/Kit.podspec", "Pod::Spec.new do |s|\n  s.name = 'Kit'\nend\n")
        try project.write("LocalPods/Kit/Sources/A.swift", "let answer = 42\n")
        try FileManager.default.createDirectory(at: project.url.appendingPathComponent("Vendor"), withIntermediateDirectories: false)
        let tool = PodPathMoveTool(storageDirectory: storage.url)

        for (source, destination) in [("LocalPods/Kit", "Missing/MovedKit"), ("LocalPods/Kit", "LocalPods/Kit/Inner"),
                                      ("LocalPods/Kit", "A/B/C/D/E"), ("LocalPods/Kit", "Vendor/../MovedKit"),
                                      ("LocalPods/Kit", "Vendor//MovedKit"), ("LocalPods/Kit", "/Vendor/MovedKit"),
                                      ("LocalPods/Kit", "Vendor/MovedKit/"), ("LocalPods/Kit", "localpods/kit")] {
            await #expect(throws: (any Error).self) { try await tool.prepare(root: project.url, source: source, destination: destination) }
        }

        let replaced = try await tool.prepare(root: project.url, source: "LocalPods/Kit", destination: "Vendor/MovedKit")
        try FileManager.default.removeItem(at: project.url.appendingPathComponent("Vendor"))
        try FileManager.default.createDirectory(at: project.url.appendingPathComponent("Vendor"), withIntermediateDirectories: false)
        await #expect(throws: (any Error).self) { try await tool.confirm(id: replaced.id) }
        #expect(FileManager.default.fileExists(atPath: project.url.appendingPathComponent("LocalPods/Kit/Kit.podspec").path))
        #expect(try await tool.pendingTransactions().isEmpty)

        let approval = try await tool.prepare(root: project.url, source: "LocalPods/Kit", destination: "Vendor/MovedKit")
        #expect(approval.previews.first?.replacement == Data("pod 'Kit', :path => 'Vendor/MovedKit'\n".utf8))
        let id = try await tool.confirm(id: approval.id)
        #expect(!FileManager.default.fileExists(atPath: project.url.appendingPathComponent("LocalPods/Kit").path))
        #expect(try String(contentsOf: project.url.appendingPathComponent("Vendor/MovedKit/Sources/A.swift"), encoding: .utf8) == "let answer = 42\n")
        let journal = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: storage.url.appendingPathComponent(id.uuidString + ".json"))) as? [String: Any])
        #expect(journal["schemaVersion"] as? Int == 2)

        let reopened = PodPathMoveTool(storageDirectory: storage.url)
        #expect(try await reopened.pendingTransactionSummaries().map(\.destination) == ["Vendor/MovedKit"])
        try await reopened.restore(transactionID: id)
        #expect(try String(contentsOf: project.url.appendingPathComponent("LocalPods/Kit/Sources/A.swift"), encoding: .utf8) == "let answer = 42\n")
        #expect(try Data(contentsOf: project.url.appendingPathComponent("Podfile")) == Data("pod 'Kit', :path => 'LocalPods/Kit'\n".utf8))
        #expect(!FileManager.default.fileExists(atPath: project.url.appendingPathComponent("Vendor/MovedKit").path))
    }

    @Test func nestedRecoveryRefusesReplacedOriginalParentAndTopLevelJournalsStayVersionOne() async throws {
        let project = try TestDirectory(), storage = try TestDirectory()
        defer { project.remove(); storage.remove() }
        try project.write("Podfile", "pod 'Kit', :path => 'LocalPods/Kit'\n")
        try project.write("LocalPods/Kit/Kit.podspec", "spec\n")
        try project.write("LocalPods/Other/keep", "unrelated\n")
        let tool = PodPathMoveTool(storageDirectory: storage.url)
        let id = try await tool.confirm(id: try await tool.prepare(root: project.url, source: "LocalPods/Kit", destination: "MovedKit").id)
        let retained = project.url.appendingPathComponent("RetainedPods")
        try FileManager.default.moveItem(at: project.url.appendingPathComponent("LocalPods"), to: retained)
        try FileManager.default.createDirectory(at: project.url.appendingPathComponent("LocalPods"), withIntermediateDirectories: false)
        await #expect(throws: (any Error).self) { try await tool.restore(transactionID: id) }
        #expect(FileManager.default.fileExists(atPath: project.url.appendingPathComponent("MovedKit/Kit.podspec").path))
        try FileManager.default.removeItem(at: project.url.appendingPathComponent("LocalPods"))
        try FileManager.default.moveItem(at: retained, to: project.url.appendingPathComponent("LocalPods"))
        try await tool.restore(transactionID: id)
        #expect(FileManager.default.fileExists(atPath: project.url.appendingPathComponent("LocalPods/Kit/Kit.podspec").path))

        try project.write("Podfile", "pod 'Kit', :path => 'Kit'\n")
        try project.write("Kit/Kit.podspec", "spec\n")
        let topLevel = try await tool.confirm(id: try await tool.prepare(root: project.url, source: "Kit", destination: "TopMoved").id)
        let journal = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: storage.url.appendingPathComponent(topLevel.uuidString + ".json"))) as? [String: Any])
        #expect(journal["schemaVersion"] as? Int == 1)
        #expect(journal["sourceParentIdentity"] == nil)
    }
}
