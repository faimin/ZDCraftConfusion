import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct FlutterCheckModelTests {
    private struct Fixture {
        let project: URL
        let runtime: URL
        let marker: URL
        let executable: URL
        init() throws {
            let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            project = base.appendingPathComponent("project")
            runtime = base.appendingPathComponent("runtime")
            try FileManager.default.createDirectory(at: project.appendingPathComponent("lib"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true)
            try Data("name: fixture_app\ndependencies:\n  flutter:\n    sdk: flutter\n".utf8).write(to: project.appendingPathComponent("pubspec.yaml"))
            try Data("void main() {}\n".utf8).write(to: project.appendingPathComponent("lib/main.dart"))
            marker = runtime.appendingPathComponent("invocations")
            executable = runtime.appendingPathComponent("flutter")
            try Data("#!/bin/sh\necho \"$1\" >> '\(marker.path)'\n".utf8).write(to: executable)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        }
        func remove() { try? FileManager.default.removeItem(at: project.deletingLastPathComponent()) }
        func invocations() -> String { (try? String(contentsOf: marker, encoding: .utf8)) ?? "" }
    }

    @Test func reviewedPrivateCopyCheckRequiresAcknowledgementAndRunsOnce() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let project = try FlutterProject.inspect(snapshot: await ProjectScanner().scan(root: fixture.project))
        let model = FlutterCheckModel()
        model.executablePath = "relative/flutter"
        await model.prepare(project)
        #expect(model.consent == nil)
        #expect(model.status.contains("绝对路径"))

        model.executablePath = fixture.executable.path
        model.runsAnalyze = false
        model.runsTest = false
        await model.prepare(project)
        #expect(model.consent == nil)

        model.runsAnalyze = true
        await model.prepare(project)
        let consent = try #require(model.consent)
        #expect(consent.checks == [.analyze])
        #expect(fixture.invocations().isEmpty)
        await model.confirm(consent, acknowledgesRisk: false)
        #expect(fixture.invocations().isEmpty)
        #expect(model.consent?.id == consent.id)
        await model.confirm(consent, acknowledgesRisk: true)
        #expect(model.result?.analyze == .passed)
        #expect(model.result?.test == .notRequested)
        #expect(fixture.invocations() == "analyze\n")
        #expect(model.consent == nil)
        await model.confirm(consent, acknowledgesRisk: true)
        #expect(fixture.invocations() == "analyze\n")
        #expect(!model.busy)
    }

    @Test func editingConfigurationRevokesPendingExecutionApproval() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let project = try FlutterProject.inspect(snapshot: await ProjectScanner().scan(root: fixture.project))
        let model = FlutterCheckModel()
        model.executablePath = fixture.executable.path
        await model.prepare(project)
        let consent = try #require(model.consent)
        model.runsTest = true
        #expect(model.consent == nil)
        await model.confirm(consent, acknowledgesRisk: true)
        #expect(fixture.invocations().isEmpty)
        #expect(model.result == nil)

        await model.prepare(project)
        let second = try #require(model.consent)
        model.reset()
        #expect(model.consent == nil)
        await model.confirm(second, acknowledgesRisk: true)
        #expect(fixture.invocations().isEmpty)
    }
}
