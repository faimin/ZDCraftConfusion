import Foundation
import Testing
@testable import ConfutionCore

struct PodRenameTests {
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
