import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct ScanSettingsModelTests {
    @Test func requestedScanKeepsSettingsAcrossStartupSuspension() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Generated"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("struct A {}".utf8).write(to: root.appendingPathComponent("Generated/A.swift"))
        let model = WorkbenchModel()
        model.scanOptions.excludedDirectoryNames.insert("Generated")
        // Enter the model synchronously until its job-save await. The main-actor
        // child then changes future settings before scan startup resumes.
        let edit = Task { @MainActor in
            var options = ScanOptions()
            options.excludedDirectoryNames.remove("Generated")
            model.scanSettingsJSON = String(decoding: try ScanSettings(options: options).exportData(), as: UTF8.self)
            model.importScanSettings()
        }
        await model.scan(root)
        try await edit.value
        #expect(model.session.snapshot?.files.isEmpty == true)
        let snapshot = model.session.snapshot
        model.scanSettingsJSON = String(decoding: try ScanSettings().exportData(), as: UTF8.self)
        model.importScanSettings()
        #expect(model.session.snapshot == snapshot)
    }

    @Test func importIsExplicitAndInvalidImportPreservesCurrentSettings() throws {
        let model = WorkbenchModel()
        var options = ScanOptions()
        options.excludedDirectoryNames.insert("Generated")
        let text = String(decoding: try ScanSettings(options: options).exportData(), as: UTF8.self)
        model.scanSettingsJSON = text
        #expect(model.scanOptions == ScanOptions())
        model.importScanSettings()
        #expect(model.scanOptions == options)
        model.scanSettingsJSON = "invalid"
        model.importScanSettings()
        #expect(model.scanOptions == options)
        model.exportScanSettings()
        #expect(try ScanSettings.importData(Data(model.scanSettingsJSON.utf8)).options == options)
    }
}
