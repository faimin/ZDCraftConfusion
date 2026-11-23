import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

@MainActor struct StegoPanelModelTests {
    @Test func changingKeyDuringProcessingCannotPublishOldKeyOutput() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // PNG fixture from the pure carrier tests, with valid chunk CRCs.
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=")!
        let source = dir.appendingPathComponent("carrier.png")
        try png.write(to: source)
        let payload = dir.appendingPathComponent("payload.bin")
        try Data("private payload".utf8).write(to: payload)
        let model = StegoPanelModel()
        try await model.load(source, asCarrier: true)
        try await model.load(payload, asCarrier: false)
        model.generateKey()
        let edit = Task { @MainActor in model.keyText = StegoContainer.generateKey().base64EncodedString() }
        await model.embed()
        await edit.value
        #expect(model.output == nil)
    }

    @Test func keyGenerationAndInputChangeInvalidateExportAndNeverPersistKey() async throws {
        let model = StegoPanelModel()
        model.generateKey()
        #expect(Data(base64Encoded: model.keyText)?.count == 32)
        let old = model.keyText
        model.generateKey()
        #expect(model.keyText != old)
        // Authentication failure or unsupported carrier must not export anything.
        await model.extract()
        #expect(model.output == nil)
        model.keyText = "not a key"
        await model.embed()
        #expect(model.output == nil)
        model.clear()
        #expect(model.keyText.isEmpty)
        #expect(model.output == nil)
        #expect(model.carrier == nil)
        #expect(model.payload == nil)
    }
}
